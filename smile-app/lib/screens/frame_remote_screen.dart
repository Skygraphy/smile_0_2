import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import '../services/media_image_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../main.dart';
import '../services/invite_service.dart';
import '../widgets/picture_sheet.dart';
import '../widgets/empty_album_guard.dart';
import '../widgets/email_dialog.dart';
import '../widgets/invite_sheet.dart';
import 'invite_code_screen.dart';
import '../services/offline_http_client.dart';
import '../services/perf.dart';

import '../services/avatar_upload.dart';
import '../services/object_picture_service.dart';
import '../services/channel_picker_service.dart';
import '../services/frame_controls.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import '../services/frame_service.dart';
import '../services/local_changes.dart';
import '../services/sync_bus.dart';
import '../widgets/album_covers.dart';
import '../widgets/frame_status.dart';
import '../widgets/friendly_error.dart';
import '../widgets/local_display.dart';
import 'create_frame_screen.dart';
import 'frame_controls_screen.dart';
import 'frame_favorites_screen.dart';
import 'frame_live_screen.dart';
import 'frame_playback_screen.dart';
import 'frame_settings_screen.dart';

/// A Frame's remote control (decided 2026-10-11): what it shows, every
/// album of it one tap away, and the everyday settings as big tiles --
/// new functions are added here as further tiles. The rarer things (name,
/// picture, device, albums, delete) stay on FrameSettingsScreen
/// ("Einstellungen & Gerät").
class FrameRemoteScreen extends StatefulWidget {
  const FrameRemoteScreen({super.key, required this.frameId, this.frame, this.spaceId, this.spaceName});

  final String frameId;
  /// What the caller already knows -- shown at once, then refreshed.
  final SmileFrame? frame;
  final String? spaceId;
  final String? spaceName;

  @override
  State<FrameRemoteScreen> createState() => _FrameRemoteScreenState();
}

class _FrameRemoteScreenState extends State<FrameRemoteScreen> with SyncReload {
  final _service = FrameService();
  late SmileFrame? _frame = widget.frame;
  late String? _spaceId = widget.spaceId;
  late String? _spaceName = widget.spaceName;
  List<FrameChannelAssignment>? _assignments;
  Map<String, ChannelWithActivity> _covers = const {};
  String? _errorMessage;

  /// Who is Frame-Admin here, and what the caller is (migrations/0089).
  FrameAdmins? _frameAdmins;

  /// Manages the Frame's Space (Admin or Co-Admin) -- not only Frame-Admin.
  /// Until known, as before: the server refuses what isn't allowed anyway.
  bool get _managesSpace => _frameAdmins?.callerManagesSpace ?? true;

  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.frame);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Tips.offerFirst(context, [(TipId.controlLevel, null), (TipId.playback, null), (TipId.favoritesRound, null)]);
    });
    unawaited(_loadFromPhoneThenServer());
  }

  @override
  bool isSyncRelevant(SyncEvent event) =>
      event.tables.contains('frames') ||
      event.tables.contains('frame_channels') ||
      event.tables.contains('channels') ||
      event.tables.contains('frame_favorites') ||
      event.tables.contains('frame_admins') ||
      event.tables.contains('frame_admin_invites');

  @override
  Future<void> onSync() async {
    if (await closeIfGone(context, table: 'frames', id: widget.frameId)) return;
    await _load();
  }

  /// What it showed last, at once from the phone -- then from the server
  /// (2026-10-12: every info page opened with a spinner first).
  Future<void> _loadFromPhoneThenServer() async {
    Perf.start('remote from phone');
    await OfflineCachingClient.fromPhone(_load);
    Perf.end('remote from phone');
    Perf.start('remote from server');
    await _load();
    Perf.end('remote from server', '${_assignments?.length} albums');
  }

  Future<void> _load() async {
    unawaited(loadFrameAlbumCovers(widget.frameId).then((c) {
      if (mounted) setState(() => _covers = c);
    }));
    unawaited(_service.listFrameAdmins(widget.frameId).then((a) {
      if (mounted) setState(() => _frameAdmins = a);
    }).catchError((Object _) {}));
    // Best effort: without it the section just doesn't show yet.
    unawaited(_service.listFavorites(widget.frameId).then((f) {
      if (mounted) setState(() => _favorites = f);
    }).catchError((Object _) {}));
    try {
      final results = await Future.wait<dynamic>([
        _service.getFrameWithSpace(widget.frameId),
        _service.listAssignedChannels(widget.frameId),
      ]);
      if (!mounted) return;
      final found = results[0] as ({SmileFrame frame, String spaceId, String spaceName});
      setState(() {
        _frame = found.frame;
        _spaceId = found.spaceId;
        _spaceName = found.spaceName;
        _assignments = results[1] as List<FrameChannelAssignment>;
        _errorMessage = null;
      });
    } catch (e) {
      if (CacheMissException.isIn(e)) return;
      if (!mounted) return;
      final shown = _assignments != null;
      setState(() {
        _assignments ??= const [];
        // Something already shows: it stays, quietly (2026-11-26).
        if (!shown) _errorMessage = SmileTexts.of(context).frameInfoLoadError(errorReason(context, e));
      });
    }
  }

  String get _shownName => frameNameOf(widget.frameId, _frame?.name ?? '');

  List<FrameChannelAssignment> get _albums => (_assignments ?? const <FrameChannelAssignment>[])
      .where((a) => !LocalChanges.instance.flag(LocalChanges.frameAlbumRemoved(widget.frameId, a.channelId)))
      .toList();

  /// What it shows right now -- an own switch included; before its first
  /// sync, its first album.
  String? get _shownChannelId {
    final albums = _albums;
    final current = LocalChanges.instance.text(LocalChanges.frameAlbum(widget.frameId)) ?? _frame?.currentChannelId;
    if (current != null && albums.any((a) => a.channelId == current)) return current;
    return albums.isEmpty ? null : albums.first.channelId;
  }

  Future<void> _showNow(FrameChannelAssignment album) async {
    if (album.channelId == _shownChannelId) return;
    if (!await confirmAlbumOnFrame(context, channelId: album.channelId, albumName: album.channelName, frameName: _shownName)) return;
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbum(widget.frameId): album.channelId},
      commit: () => _service.showChannelNow(frameId: widget.frameId, channelId: album.channelId),
      affects: tablesChanged({'frames'}, spaceIds: {?_spaceId}),
    );
    if (saved && mounted) await _load();
  }

  /// Optimistic: the tile flips at once; a failure says why and reloads.
  Future<void> _setVideoSound(bool value) async {
    final frame = _frame;
    if (frame == null) return;
    setState(() => _frame = frame.copyWith(videoSound: value));
    await _save(() => _service.setVideoSound(frameId: widget.frameId, enabled: value));
  }

  /// The Frame's Lieblingsbilder (newest marked first); null until loaded.
  List<FrameFavorite>? _favorites;

  Future<void> _openFavorites() async {
    unawaited(Tips.markUsed(TipId.favoritesRound));
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FrameFavoritesScreen(frameId: widget.frameId, frameName: _shownName, frameService: _service),
      ),
    );
    if (mounted) await _load();
  }

  /// The album strip always shows the running album (2026-10-14): it
  /// scrolls there when the page opens and whenever another one runs.
  static const _albumTileWidth = 84.0;
  final _albumStrip = ScrollController();
  String? _scrolledTo;

  void _keepShownVisible(List<FrameChannelAssignment> albums, String? shownId) {
    if (shownId == null || shownId == _scrolledTo) return;
    final index = albums.indexWhere((a) => a.channelId == shownId);
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_albumStrip.hasClients) return;
      final position = _albumStrip.position;
      const step = _albumTileWidth + SmileSpacing.m;
      final left = index * step;
      // Already fully in view: leave it where it is.
      if (left >= position.pixels && left + _albumTileWidth <= position.pixels + position.viewportDimension) {
        _scrolledTo = shownId;
        return;
      }
      // Otherwise centred, as far as the strip goes.
      final target = (left - (position.viewportDimension - _albumTileWidth) / 2).clamp(0.0, position.maxScrollExtent);
      _scrolledTo = shownId;
      unawaited(_albumStrip.animateTo(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOut));
    });
  }

  @override
  void dispose() {
    _albumStrip.dispose();
    super.dispose();
  }

  /// "+" in the album strip: another album of the Space (or shared with
  /// it) onto this Frame -- it runs right away.
  Future<void> _addAlbum() async {
    final t = SmileTexts.of(context);
    final spaceId = _spaceId;
    if (spaceId == null) return;
    final List<AssignableChannel> choices;
    try {
      choices = await _service.listUnassignedChannelsInSpace(spaceId: spaceId, frameId: widget.frameId);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (choices.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t.addAlbumToFrame),
          content: Text(t.noMoreAlbums),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.close))],
        ),
      );
      return;
    }
    final picked = await showDialog<AssignableChannel>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t.addAlbumToFrame),
        children: [
          for (final album in choices)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(album),
              child: Row(
                children: [
                  albumCover(album.channelId, album.channelName, _covers, size: 32),
                  const SizedBox(width: SmileSpacing.m),
                  Expanded(child: Text(album.channelName)),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    if (!await confirmAlbumOnFrame(context, channelId: picked.channelId, albumName: picked.channelName, frameName: _shownName)) return;
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbum(widget.frameId): picked.channelId},
      commit: () async {
        await _service.assignChannel(frameId: widget.frameId, channelId: picked.channelId);
        await _service.showChannelNow(frameId: widget.frameId, channelId: picked.channelId);
      },
      affects: tablesChanged({'frames', 'frame_channels'}, spaceIds: {spaceId}),
    );
    if (saved && mounted) await _load();
  }

  /// The remote control (2026-10-14): carried out by the Frame at once,
  /// whatever its control level. Fire and forget -- a Frame that is
  /// offline simply doesn't move.
  bool _remotePaused = false;

  Future<void> _command(String command) async {
    unawaited(HapticFeedback.selectionClick());
    if (command == 'pause' || command == 'play') setState(() => _remotePaused = command == 'pause');
    try {
      await _service.sendCommand(frameId: widget.frameId, command: command);
    } catch (_) {}
  }

  /// "Neueste" as tapped here, until the Frame has reported it (its
  /// playing_round comes back with its next sync, usually within seconds).
  ({bool on, DateTime at})? _newestTapped;

  bool _newestPlaying(SmileFrame frame) => _playingRound(frame) == 'newest';

  /// The round the Frame plays, with a "Neueste" tap counted at once, so the
  /// button, the album header and the marked album agree (2026-12-07).
  String? _playingRound(SmileFrame frame) {
    final tapped = _newestTapped;
    if (tapped != null && DateTime.now().difference(tapped.at) < const Duration(seconds: 20)) {
      return tapped.on ? 'newest' : (frame.playingRound == 'newest' ? null : frame.playingRound);
    }
    return frame.playingRound;
  }

  void _newest(bool on) {
    setState(() => _newestTapped = (on: on, at: DateTime.now()));
    unawaited(_command(on ? 'newest' : 'round_end'));
  }

  Future<void> _openPage(Widget Function(SmileFrame frame, String? spaceId) page) async {
    final frame = _frame;
    if (frame == null) return;
    final shown = page(frame, _spaceId);
    if (shown is FramePlaybackScreen) unawaited(Tips.markUsed(TipId.playback));
    if (shown is FrameControlsScreen) unawaited(Tips.markUsed(TipId.controlLevel));
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => shown));
    if (mounted) await _load();
  }

  String _levelName(SmileTexts t, SmileFrame frame) =>
      switch (frame.controlLevel ?? FrameControlLevels.levelOf(frame.controls)) {
        1 => t.level1,
        2 => t.level2,
        3 => t.level3,
        4 => t.level4,
        5 => t.level5,
        _ => t.levelCustom,
      };

  String _playbackSummary(SmileTexts t, SmileFrame frame) => [
        switch (frame.contentMode) {
          'rotate' => t.contentRotate,
          'recent' => t.recentLast(frame.recentCount),
          'favorites' => t.contentFavorites,
          _ => t.contentAlbum,
        },
        switch (frame.playOrder) {
          'newest' => t.orderNewest,
          'shuffle' => t.orderShuffle,
          _ => t.orderOldest,
        },
        frame.intervalSeconds == 60 ? t.oneMinute : t.secondsValue(frame.intervalSeconds),
      ].join(' · ');

  Future<void> _save(Future<void> Function() save) async {
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: save,
      affects: tablesChanged({'frames'}, spaceIds: {?_spaceId}),
    );
    if (!saved && mounted) await _load();
  }

  /// Another device takes this Frame's place (its albums, settings and
  /// Lieblingsbilder stay).
  Future<void> _connectOther() async {
    final frame = _frame;
    final spaceId = _spaceId;
    if (frame == null || spaceId == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CreateFrameScreen(spaceId: spaceId, existingFrame: frame)),
    );
    if (mounted) await _load();
  }

  Future<void> _changePicture() async {
    final frame = _frame;
    if (frame == null) return;
    final changed = await changeObjectPicture(
      context,
      kind: ObjectKind.frame,
      id: frame.id,
      name: _shownName,
      hasCustomPicture: frame.avatarPath != null,
    );
    if (changed && mounted) await _load();
  }

  Future<void> _openSettings() async {
    final frame = _frame;
    final spaceId = _spaceId;
    if (frame == null || spaceId == null) return;
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FrameSettingsScreen(
          frame: frame,
          spaceId: spaceId,
          spaceName: _spaceName,
          frameService: _service,
          managesSpace: _managesSpace,
        ),
      ),
    );
    if (!mounted) return;
    // The Frame is gone: no remote for it any more (Fund 47, 2026-10-27).
    if (deleted == true) {
      // Only if still on top (see FrameSettingsScreen._delete).
      if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop();
      return;
    }
    await _load();
  }

  // --- Frame-Admin (migrations/0089) ------------------------------------

  Future<void> _inviteFrameAdmin() async {
    final t = SmileTexts.of(context);
    final already = {for (final a in _frameAdmins?.admins ?? const <FrameAdminPerson>[]) a.userId};
    final title = t.frameAdminFor(_shownName);
    await showInviteSheet(
      context,
      title: title,
      people: InviteService().knownPeople(),
      whyNot: (p) => already.contains(p.userId) ? t.alreadyFrameAdmin : null,
      onPerson: (person) => _inviteFrameAdminDone(
        person.name,
        () => _service.inviteFrameAdmin(frameId: widget.frameId, userId: person.userId),
      ),
      // Only in person: a forwarded code must never make anyone Frame-Admin.
      onShowQr: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InviteCodeScreen(
            kind: InviteKind.frameAdmin,
            targetId: widget.frameId,
            title: title,
            hint: t.qrScanHintFrameAdmin,
          ),
        ),
      ),
      onEmail: _inviteFrameAdminByEmail,
    );
    if (mounted) await _load();
  }

  Future<void> _inviteFrameAdminDone(String name, Future<void> Function() invite) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await invite();
      messenger.showSnackBar(SnackBar(content: Text(t.inviteSentTo(name))));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  Future<void> _inviteFrameAdminByEmail() async {
    final t = SmileTexts.of(context);
    final email = await showDialog<String>(
      context: context,
      builder: (context) => EmailDialog(title: t.inviteFrameAdmin, explanation: t.frameAdminHint, confirmLabel: t.actionInvite),
    );
    if (email == null || email.trim().isEmpty) return;
    await _inviteFrameAdminDone(email.trim(), () => _service.inviteFrameAdmin(frameId: widget.frameId, email: email.trim()));
  }

  /// A Frame-Admin (or an invite): who it is -- and, where allowed, end it.
  Future<void> _frameAdminActions(FrameAdminPerson person) async {
    final t = SmileTexts.of(context);
    final isMe = person.userId == supabase.auth.currentUser?.id;
    final pending = person.inviteId != null;
    final name = isMe ? t.you : (person.name ?? '');
    Future<void> act(BuildContext sheetContext, Future<void> Function() action) async {
      Navigator.of(sheetContext).pop();
      await action();
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SmileAvatar(name: person.name ?? '', avatarUrl: person.avatarUrl, size: 64),
            const SizedBox(height: SmileSpacing.s),
            Text(name, style: Theme.of(sheetContext).textTheme.titleMedium),
            Padding(
              padding: const EdgeInsets.fromLTRB(SmileSpacing.l, SmileSpacing.s, SmileSpacing.l, SmileSpacing.m),
              child: Text(
                pending ? t.frameAdminInvited : t.frameAdminPersonHint(_shownName),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant),
              ),
            ),
            if (pending && _managesSpace)
              SmileActionRow(
                icon: SmileIcons.close,
                label: t.withdrawInvite,
                destructive: true,
                onTap: () => act(sheetContext, () => _runFrameAdmin(() => _service.withdrawFrameAdminInvite(person.inviteId!))),
              ),
            if (!pending && isMe)
              SmileActionRow(
                icon: SmileIcons.leave,
                label: t.giveUpFrameAdmin,
                destructive: true,
                onTap: () => act(sheetContext, () => _endFrameAdmin(person, self: true)),
              )
            else if (!pending && _managesSpace)
              SmileActionRow(
                icon: SmileIcons.close,
                label: t.endFrameAdmin,
                destructive: true,
                onTap: () => act(sheetContext, () => _endFrameAdmin(person, self: false)),
              ),
            const SizedBox(height: SmileSpacing.m),
          ],
        ),
      ),
    );
  }

  Future<void> _endFrameAdmin(FrameAdminPerson person, {required bool self}) async {
    final t = SmileTexts.of(context);
    final navigator = Navigator.of(context);
    final name = person.name ?? '';
    final confirmed = await showSmileConfirmDialog(
      context,
      title: self ? '${t.giveUpFrameAdmin}?' : t.endFrameAdminTitle(name),
      message: self ? t.giveUpFrameAdminMessage(_shownName) : t.endFrameAdminMessage(name, _shownName),
      names: [name, _shownName],
      confirmLabel: self ? t.giveUpFrameAdmin : t.endFrameAdmin,
      destructive: true,
    );
    if (!confirmed) return;
    final done = await _runFrameAdmin(() => _service.removeFrameAdmin(frameId: widget.frameId, userId: person.userId));
    // Given up: this Frame is no longer the caller's to see.
    if (done && self && !_managesSpace) navigator.pop();
  }

  Future<bool> _runFrameAdmin(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) await _load();
      return true;
    } catch (e) {
      if (mounted) setState(() => _errorMessage = SmileTexts.of(context).actionFailed(errorReason(context, e)));
      return false;
    }
  }

  // --- Am Frame entsperren (Kindersperre, migrations/0089) ----------------

  Future<void> _setUnlockCode() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final first = await _askCode(t.unlockCodeTitle(_shownName), t.unlockCodeDialogHint);
    if (first == null || !mounted) return;
    final second = await _askCode(t.unlockCodeTitle(_shownName), t.unlockCodeRepeat);
    if (second == null) return;
    if (first != second) {
      messenger.showSnackBar(SnackBar(content: Text(t.unlockCodeMismatch)));
      return;
    }
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: () => _service.setUnlockCode(frameId: widget.frameId, code: first),
      affects: tablesChanged({'frames'}, spaceIds: {?_spaceId}),
    );
    if (saved) messenger.showSnackBar(SnackBar(content: Text(t.unlockCodeSaved)));
    if (mounted) await _load();
  }

  Future<void> _removeUnlockCode() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: '${t.unlockRemoveCode}?',
      message: t.unlockRemoveMessage,
      confirmLabel: t.unlockRemoveCode,
      destructive: true,
    );
    if (!confirmed) return;
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: () => _service.removeUnlockCode(widget.frameId),
      affects: tablesChanged({'frames'}, spaceIds: {?_spaceId}),
    );
    if (saved) messenger.showSnackBar(SnackBar(content: Text(t.unlockCodeRemoved)));
    if (mounted) await _load();
  }

  Future<String?> _askCode(String title, String hint) =>
      showDialog<String>(context: context, builder: (_) => _CodeDialog(title: title, hint: hint));

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final frame = _frame;
    final albums = _albums;
    final shownId = _shownChannelId;
    _keepShownVisible(albums, shownId);

    return Scaffold(
      appBar: AppBar(
        title: SmileFitText(_shownName),
        // ⋮ instead of the gear (2026-10-16), like on every page.
        actions: [
          PopupMenuButton<VoidCallback>(
            icon: const Icon(SmileIcons.more),
            tooltip: t.moreOptions,
            onSelected: (action) => action(),
            itemBuilder: (context) {
              PopupMenuItem<VoidCallback> item(IconData icon, String label, VoidCallback onTap) => PopupMenuItem(
                    value: onTap,
                    child: Row(children: [Icon(icon, size: 20), const SizedBox(width: SmileSpacing.m), Text(label)]),
                  );
              return [
                item(SmileIcons.settings, t.settingsAndDevice, _openSettings),
                if (_managesSpace) item(SmileIcons.picture, t.changeObjectPicture, _changePicture),
                item(SmileIcons.heart, t.favorites, _openFavorites),
                item(SmileIcons.playback, t.playbackTitle, () {
                  unawaited(_openPage((f, spaceId) => FramePlaybackScreen(frame: f, spaceId: spaceId, frameService: _service)));
                }),
                item(SmileIcons.controls, t.controlsTitle, () {
                  unawaited(_openPage((f, spaceId) => FrameControlsScreen(frame: f, spaceId: spaceId, frameService: _service)));
                }),
                // Offline (e.g. the tablet shows "Frame verbinden" again):
                // the same or a new tablet -- "another device" misled
                // (2026-11-24).
                if (_managesSpace)
                  PopupMenuItem(
                    value: _connectOther,
                    child: Row(
                      children: [
                        const Icon(SmileIcons.scan, size: 20),
                        const SizedBox(width: SmileSpacing.m),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_frame?.isOnline ?? false ? t.connectOtherDevice : t.reconnectFrame),
                              Text(
                                _frame?.isOnline ?? false ? t.connectOtherDeviceSub : t.reconnectFrameSub,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ];
            },
          ),
        ],
      ),
      body: frame == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: SmileReadableWidth.padding(
                    context, EdgeInsets.fromLTRB(SmileSpacing.m, SmileSpacing.m, SmileSpacing.m, SmileSpacing.m)),
                children: [
                  Center(
                    // Like an album's or a Space's picture (2026-11-24).
                    child: SmileEditablePicture(
                      tooltip: t.changeObjectPicture,
                      onEdit: _managesSpace ? _changePicture : null,
                      child: SmileStatusDot(
                        online: frame.isOnline,
                        child: objectPicture(
                          key: LocalChanges.framePicture(widget.frameId),
                          name: _shownName,
                          serverUrl: avatarPathToUrl(frame.avatarPath),
                          size: 72,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: SmileSpacing.s),
                  Text(
                    frameStatusLine(t, frame, spaceName: _spaceName),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: SmileSpacing.s),
                      child: Text(_errorMessage!, textAlign: TextAlign.center, style: TextStyle(color: scheme.error)),
                    ),
                  const SizedBox(height: SmileSpacing.l),

                  // --- Its albums: the one running marked, a tap runs another,
                  // "+" adds one (2026-10-14: "Läuft gerade" and "Album
                  // wechseln" showed the same thing twice).
                  _Card(
                    children: [
                      // A round or not one album: said here, and no album is
                      // marked "läuft gerade" (2026-10-14).
                      // "Bearbeiten" here instead of a separate "Alben
                      // verwalten" row further down (2026-12-12).
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _Label(
                              framePlaysLabel(t, contentMode: frame.contentMode, playingRound: _playingRound(frame)) == null
                                  ? t.albums
                                  : [
                                      t.albums,
                                      [t.nowRunning, framePlaysLabel(t, contentMode: frame.contentMode, playingRound: _playingRound(frame))!].join(': '),
                                    ].join(' · '),
                            ),
                          ),
                          InkWell(
                            onTap: _openSettings,
                            child: Text(t.editAction, style: TextStyle(color: scheme.primary, fontSize: 13.5)),
                          ),
                        ],
                      ),
                      SizedBox(
                        // Two lines for album names (2026-12-12).
                        height: 128,
                        child: ListView.separated(
                          controller: _albumStrip,
                          scrollDirection: Axis.horizontal,
                          itemCount: albums.length + 1,
                          separatorBuilder: (_, _) => const SizedBox(width: SmileSpacing.m),
                          itemBuilder: (context, i) {
                            if (i == albums.length) {
                              return InkWell(
                                borderRadius: BorderRadius.circular(SmileRadius.m),
                                onTap: _addAlbum,
                                child: SizedBox(
                                  width: _albumTileWidth,
                                  child: Column(
                                    children: [
                                      Container(
                                        width: 58,
                                        height: 58,
                                        margin: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(SmileRadius.m),
                                          border: Border.all(color: scheme.outlineVariant, width: 1.5),
                                        ),
                                        child: Icon(SmileIcons.add, color: scheme.primary, size: 28),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(t.addShort, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                                    ],
                                  ),
                                ),
                              );
                            }
                            final album = albums[i];
                            final current = album.channelId == shownId &&
                                framePlaysLabel(t, contentMode: frame.contentMode, playingRound: _playingRound(frame)) == null;
                            return InkWell(
                              borderRadius: BorderRadius.circular(SmileRadius.m),
                              onTap: () => _showNow(album),
                              child: SizedBox(
                                width: _albumTileWidth,
                                child: Column(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(SmileRadius.m + 3),
                                        border: Border.all(color: current ? scheme.primary : Colors.transparent, width: 3),
                                      ),
                                      child: albumCover(album.channelId, album.channelName, _covers, size: 52),
                                    ),
                                    const SizedBox(height: 4),
                                    _AlbumName(
                                      albumNameOf(album.channelId, album.channelName),
                                      color: current ? scheme.onSurface : scheme.onSurfaceVariant,
                                    ),
                                    // Always in full -- only the album name is
                                    // shortened (2026-10-14).
                                    if (current)
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          t.nowRunning,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.primary),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: SmileSpacing.m),

                  // --- Remote control (2026-10-14) ----------------------------
                  _Card(
                    children: [
                      _Label(t.remoteTitle),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _RoundButton(icon: SmileIcons.previous, tooltip: t.ctrlBack, label: t.ctrlBack, onTap: () => _command('back')),
                          _RoundButton(
                            icon: _remotePaused ? SmileIcons.playFilled : SmileIcons.pause,
                            tooltip: _remotePaused ? t.ctrlPlay : t.ctrlPause,
                            label: _remotePaused ? t.slideshowResume : t.slideshowPause,
                            main: true,
                            onTap: () => _command(_remotePaused ? 'play' : 'pause'),
                          ),
                          _RoundButton(icon: SmileIcons.nextItem, tooltip: t.ctrlNext, label: t.ctrlNext, onTap: () => _command('next')),
                        ],
                      ),
                      const SizedBox(height: SmileSpacing.m),
                      SizedBox(
                        width: double.infinity,
                        // While the Frame plays the newest round the same
                        // button ends it (Ernst 2026-11-30).
                        child: _newestPlaying(frame)
                            ? FilledButton.tonalIcon(
                                icon: const Icon(SmileIcons.close),
                                label: Text(t.remoteNewestStop),
                                onPressed: () => _newest(false),
                              )
                            : FilledButton.tonalIcon(
                                icon: const Icon(SmileIcons.newest),
                                label: Text(t.remoteNewest(20)),
                                onPressed: () => _newest(true),
                              ),
                      ),
                      // What the Frame shows right now (2026-11-18): only the
                      // Space's Admin and Co-Admins.
                      if (_frameAdmins != null && _managesSpace) ...[
                        const SizedBox(height: SmileSpacing.s),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            icon: const Icon(SmileIcons.viewer),
                            label: Text(t.liveOpen),
                            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => FrameLiveScreen(frameId: widget.frameId, frameName: _shownName),
                            )),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: SmileSpacing.m),

                  // --- Lieblingsbilder (2026-10-14) -----------------------------
                  _Card(
                    children: [
                      Row(
                        children: [
                          Expanded(child: _Label(t.favoritesCount((_favorites ?? const []).length))),
                          // Nothing to see with none yet (2026-12-12).
                          if ((_favorites ?? const []).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: SmileSpacing.s),
                            child: InkWell(
                              onTap: _openFavorites,
                              child: Text(t.favoritesSeeAll, style: TextStyle(color: scheme.primary, fontSize: 13.5)),
                            ),
                          ),
                        ],
                      ),
                      if ((_favorites ?? const []).isEmpty)
                        Text(t.favoritesEmptyHint, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13))
                      else
                        InkWell(
                          onTap: _openFavorites,
                          child: Row(
                            children: [
                              for (final favorite in _favorites!.take(4))
                                Padding(
                                  padding: const EdgeInsets.only(right: SmileSpacing.s),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(SmileRadius.m),
                                    child: SizedBox(
                                      width: 56,
                                      height: 56,
                                      child: favorite.item.thumbnailUrl == null
                                          ? ColoredBox(color: scheme.surfaceContainerHighest)
                                          : CachedNetworkImage(
                                              imageUrl: favorite.item.thumbnailUrl!,
                                              cacheManager: mediaImageCache,
                                              cacheKey: '${favorite.item.id}_grid',
                                              fit: BoxFit.cover,
                                              fadeInDuration: Duration.zero,
                                              errorWidget: (_, _, _) => ColoredBox(color: scheme.surfaceContainerHighest),
                                            ),
                                    ),
                                  ),
                                ),
                              if (_favorites!.length > 4)
                                Container(
                                  width: 56,
                                  height: 56,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(SmileRadius.m),
                                  ),
                                  child: Text('+${_favorites!.length - 4}', style: TextStyle(color: scheme.onSurfaceVariant)),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: SmileSpacing.m),

                  // Sound is a row with a switch like the others (2026-12-12:
                  // it was a lone tile that looked different).
                  _Card(
                    padding: EdgeInsets.zero,
                    children: [
                      SwitchListTile(
                        secondary: Icon(frame.videoSound ? SmileIcons.soundOn : SmileIcons.soundOff),
                        title: Text(t.tileVideoSound),
                        value: frame.videoSound,
                        onChanged: _setVideoSound,
                      ),
                      ListTile(
                        leading: const Icon(SmileIcons.playback),
                        title: Text(t.playbackTitle),
                        subtitle: Text(_playbackSummary(t, frame)),
                        trailing: Icon(SmileIcons.chevron, size: 16, color: scheme.onSurfaceVariant),
                        onTap: () => _openPage(
                          (f, spaceId) => FramePlaybackScreen(frame: f, spaceId: spaceId, frameService: _service),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(SmileIcons.controls),
                        title: Text(t.controlsTitle),
                        subtitle: Text(_levelName(t, frame)),
                        trailing: Icon(SmileIcons.chevron, size: 16, color: scheme.onSurfaceVariant),
                        onTap: () => _openPage(
                          (f, spaceId) => FrameControlsScreen(frame: f, spaceId: spaceId, frameService: _service),
                        ),
                      ),
                      SmileActionRow(icon: SmileIcons.settings, label: t.settingsAndDevice, onTap: _openSettings),
                    ],
                  ),

                  // --- Frame-Admin (migrations/0089) ------------------------
                  if (_frameAdmins != null && (_managesSpace || _frameAdmins!.callerIsFrameAdmin)) ...[
                    const SizedBox(height: SmileSpacing.m),
                    _Card(
                      children: [
                        _Label(t.roleFrameAdmin),
                        if (_frameAdmins!.admins.isEmpty && _frameAdmins!.pending.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: SmileSpacing.s),
                            child: Text(t.frameAdminHint, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                          ),
                        for (final person in [..._frameAdmins!.admins, ..._frameAdmins!.pending])
                          InkWell(
                            borderRadius: BorderRadius.circular(SmileRadius.m),
                            onTap: () => _frameAdminActions(person),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: SmileSpacing.s),
                              child: Row(
                                children: [
                                  SmileAvatar(name: person.name ?? '', avatarUrl: person.avatarUrl, size: 40),
                                  const SizedBox(width: SmileSpacing.m),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          person.userId == supabase.auth.currentUser?.id ? t.you : (person.name ?? ''),
                                          style: const TextStyle(fontSize: 15),
                                        ),
                                        if (person.inviteId != null)
                                          Text(t.frameAdminInvited, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                                      ],
                                    ),
                                  ),
                                  if (person.inviteId == null) const SmileRoleBadge(role: SmileRole.frameAdmin),
                                ],
                              ),
                            ),
                          ),
                        if (_managesSpace)
                          SmileActionRow(
                            icon: SmileIcons.add,
                            label: _frameAdmins!.admins.isEmpty && _frameAdmins!.pending.isEmpty
                                ? t.inviteFrameAdmin
                                : t.inviteMoreFrameAdmin,
                            onTap: _inviteFrameAdmin,
                          ),
                      ],
                    ),
                  ],

                  // --- Am Frame entsperren (Kindersperre) -------------------
                  const SizedBox(height: SmileSpacing.m),
                  _Card(
                    children: [
                      _Label(t.unlockSection),
                      Text(t.unlockHint, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                      const SizedBox(height: SmileSpacing.s),
                      Text(
                        frame.hasUnlockCode ? t.unlockCodeIsSet : t.unlockNoCode,
                        style: TextStyle(fontSize: 13, color: frame.hasUnlockCode ? scheme.primary : scheme.onSurfaceVariant),
                      ),
                      SmileActionRow(
                        icon: SmileIcons.lock,
                        label: frame.hasUnlockCode ? t.unlockChangeCode : t.unlockSetCode,
                        onTap: _setUnlockCode,
                      ),
                      if (frame.hasUnlockCode)
                        SmileActionRow(
                          icon: SmileIcons.lockOpen,
                          label: t.unlockRemoveCode,
                          destructive: true,
                          onTap: _removeUnlockCode,
                        ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// Four digits, hidden, for the Frame's unlock code.
class _CodeDialog extends StatefulWidget {
  const _CodeDialog({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final scheme = Theme.of(context).colorScheme;
    final typed = _controller.text.length;
    final ready = typed == 4;
    // One box per digit (Ernst 2026-11-30). A single invisible field lies
    // over the boxes and takes the typing, so the keyboard, backspace and
    // the testsuite work as before; the boxes only show it.
    Widget box(int i, double width) {
      final active = i == typed;
      return Container(
        width: width,
        height: 60,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(SmileRadius.m),
          border: Border.all(color: active ? scheme.primary : scheme.outlineVariant, width: 2),
        ),
        child: i < typed
            ? Container(width: 12, height: 12, decoration: BoxDecoration(color: scheme.onSurface, shape: BoxShape.circle))
            : active
                ? Container(width: 2, height: 26, color: scheme.primary)
                : null,
      );
    }

    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.hint),
          const SizedBox(height: SmileSpacing.l),
          Stack(
            children: [
              // Narrow screens: the boxes get narrower instead of running
              // out of the dialog (testsuite 2026-12-07, 12 px overflow).
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = ((constraints.maxWidth - 3 * 12) / 4).clamp(36.0, 52.0);
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < 4; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        box(i, width),
                      ],
                    ],
                  );
                },
              ),
              Positioned.fill(
                child: Opacity(
                  opacity: 0,
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    showCursor: false,
                    enableInteractiveSelection: false,
                    keyboardType: TextInputType.number,
                    maxLength: 4,
                    decoration: const InputDecoration(border: InputBorder.none, counterText: ''),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (value) {
                      if (value.length == 4) Navigator.of(context).pop(value);
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.actionCancel)),
        TextButton(onPressed: ready ? () => Navigator.of(context).pop(_controller.text) : null, child: Text(t.actionConfirm)),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children, this.padding = const EdgeInsets.all(SmileSpacing.m)});

  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    // A Material, not a coloured Container: ListTiles paint their ink on it
    // (Crashlytics 2026-10-15).
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(SmileRadius.l),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: SmileSpacing.s),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(fontSize: 11.5, letterSpacing: 0.8, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}

/// A remote-control button: round and big; coral for the main one.
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.label, required this.onTap, this.main = false});

  final IconData icon;
  final String tooltip;

  /// The word under the button (2026-11-26): bare symbols said nothing.
  final String label;
  final VoidCallback onTap;
  final bool main;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: tooltip,
          child: Material(
            color: main ? scheme.primary : scheme.surfaceContainerHighest,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: 64,
                height: 64,
                child: Icon(icon, size: 28, color: main ? scheme.onPrimary : scheme.onSurface),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

/// An album name under its cover on the Frame page (2026-12-12): up to two
/// lines, broken only between words -- a word too long for the tile makes
/// the text a little smaller instead of being cut in half.
class _AlbumName extends StatelessWidget {
  const _AlbumName(this.name, {required this.color});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    return LayoutBuilder(builder: (context, box) {
      var size = 11.5;
      final words = name.split(RegExp(r'\s+'));
      bool fits(double s) => words.every((word) {
            final painter = TextPainter(
              text: TextSpan(text: word, style: DefaultTextStyle.of(context).style.copyWith(fontSize: s)),
              maxLines: 1,
              textDirection: direction,
              textScaler: scaler,
            )..layout();
            return painter.width <= box.maxWidth;
          });
      while (size > 9.5 && !fits(size)) {
        size -= 0.5;
      }
      return Text(
        name,
        maxLines: 2,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: size, color: color),
      );
    });
  }
}
