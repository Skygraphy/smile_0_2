import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/perf.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../widgets/friendly_error.dart';

import '../main.dart';
import '../services/avatar_upload.dart';
import '../services/channel_picker_service.dart';
import '../services/channel_service.dart';
import '../services/local_changes.dart';
import '../services/space_service.dart';
import '../services/sync_bus.dart';
import '../widgets/local_display.dart';
import '../widgets/album_covers.dart';
import '../widgets/home_slideshow.dart';
import '../widgets/top_bar_actions.dart';
import '../services/offline.dart';
import 'album_info_screen.dart';
import 'channel_feed_screen.dart';
import 'scan_code_screen.dart';
import 'space_info_screen.dart';

/// The app's new landing screen. WhatsApp's chat list shows conversations
/// sorted by recency, not a device/contact hierarchy first -- Spaces and
/// Frames are infrastructure (device routing, ownership), the Channel is
/// where photo-exchange (the actual "communication") happens, so this
/// replaces the old Space-first home screen (spaces_screen.dart, now
/// "Meine Spaces", a secondary admin area reachable from the overflow
/// menu) with a flat list of every channel the caller can see, sorted by
/// most recent activity -- see project_ui-redesign-concepts memory for
/// the reasoning behind this.
class ChannelsHomeScreen extends StatefulWidget {
  ChannelsHomeScreen({super.key, ChannelPickerService? channelPickerService})
      : channelPickerService = channelPickerService ?? ChannelPickerService();

  final ChannelPickerService channelPickerService;


  @override
  State<ChannelsHomeScreen> createState() => _ChannelsHomeScreenState();
}

/// A Space the caller manages -- where "Neues Album" can put an album.
class _ManagedSpace {
  const _ManagedSpace({required this.id, required this.name, required this.albums, required this.frames, this.avatarPath});

  final String id;
  final String name;
  final int albums;
  final int frames;
  final String? avatarPath;
}

class _ChannelsHomeScreenState extends State<ChannelsHomeScreen> with SyncReload {
  List<ChannelWithActivity>? _channels;
  String? _errorMessage;

  /// Spaces the caller manages (Admin or Co-Admin -- spaces_select returns
  /// only those); empty for a plain Member, who then gets no "Neues Album".
  List<_ManagedSpace> _managed = const [];

  /// Spaces the caller manages (Admin/Co-Admin): their albums can get
  /// "Person einladen" from the menu (2026-11-26).
  Set<String> _managerSpaces = const {};

  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.albums);
    });
    // The list as last loaded shows at once (also offline), then refreshes.
    widget.channelPickerService.cachedMyChannels().then((cached) {
      if (cached != null && mounted && _channels == null) {
        setState(() => _channels = cached);
        Perf.mark('album list shown (from the phone)');
      }
    });
    _load();
  }

  @override
  Future<void> onSync() => _load();

  bool _tipOffered = false;
  final _tipAnchors = (camera: GlobalKey(), news: GlobalKey(), menu: GlobalKey());

  /// One tip for the start page (2026-10-18), once the albums are there.
  void _offerTip() {
    if (_tipOffered || !mounted || (_channels ?? const []).isEmpty) return;
    _tipOffered = true;
    Tips.offerFirst(context, [
      (TipId.quickCapture, _tipAnchors.camera),
      if (_managed.isNotEmpty) (TipId.newAlbum, _tipAnchors.menu),
      (TipId.newsIcon, _tipAnchors.news),
    ]);
  }

  Future<void> _load() async {
    unawaited(_loadManaged().then((_) => _offerTip()));
    Perf.start('album list');
    try {
      final channels = await widget.channelPickerService.listMyChannelsWithActivity();
      Perf.end('album list', '${channels.length} albums');
      Perf.mark('album list shown');
      if (!mounted) return;
      setState(() {
        _channels = channels;
        _errorMessage = null;
      });
      _offerTip();
    } catch (e) {
      if (!mounted) return;
      final offline = Offline.isConnectionError(e);
      final shown = _channels != null;
      setState(() {
        _channels ??= const [];
        // Offline: the hint above says it; the list as last loaded stays.
        // Something already shows: it stays, quietly (2026-11-26).
        if (!shown) _errorMessage = offline ? null : SmileTexts.of(context).albumsLoadError(errorReason(context, e));
      });
    }
  }


  Future<void> _loadManaged() async {
    try {
      final results = await Future.wait<dynamic>([
        supabase.from('spaces').select('id, name, avatar_path').order('created_at'),
        supabase.from('channels').select('space_id'),
        supabase.from('frames').select('space_id'),
        // Spaces this person may create albums in without managing them
        // ("Darf Alben anlegen", migrations/0109).
        supabase.rpc('album_creator_spaces').then((r) => r as List, onError: (Object _) => const <dynamic>[]),
      ]);
      Map<String, int> countBySpace(List rows) {
        final counts = <String, int>{};
        for (final row in rows.cast<Map<String, dynamic>>()) {
          final id = row['space_id'] as String;
          counts[id] = (counts[id] ?? 0) + 1;
        }
        return counts;
      }

      final albums = countBySpace(results[1] as List);
      final frames = countBySpace(results[2] as List);
      if (!mounted) return;
      setState(() {
        _managerSpaces = {for (final row in (results[0] as List).cast<Map<String, dynamic>>()) row['id'] as String};
        _managed = [
          for (final row in (results[0] as List).cast<Map<String, dynamic>>())
            _ManagedSpace(
              id: row['id'] as String,
              name: row['name'] as String,
              albums: albums[row['id']] ?? 0,
              frames: frames[row['id']] ?? 0,
              avatarPath: row['avatar_path'] as String?,
            ),
          for (final row in (results[3] as List).cast<Map<String, dynamic>>())
            _ManagedSpace(
              id: row['id'] as String,
              name: row['name'] as String,
              albums: row['albums'] as int? ?? 0,
              frames: row['frames'] as int? ?? 0,
              avatarPath: row['avatar_path'] as String?,
            ),
        ];
      });
    } catch (_) {
      // Offline or the like: the menu keeps what it knew.
    }
  }

  /// "Neues Album" from the ⋮ menu (2026-10-13, like WhatsApp's "Neue
  /// Gruppe"): straight to the name with one Space, else first which
  /// Space; the new album opens right away.
  Future<void> _newAlbum() async {
    unawaited(Tips.markUsed(TipId.newAlbum));
    final t = SmileTexts.of(context);
    final navigator = Navigator.of(context);
    final spaces = _managed;
    if (spaces.isEmpty) return;
    final space = spaces.length == 1 ? spaces.single : await _pickSpace(spaces);
    if (space == null || !mounted) return;
    final shownSpace = spaceNameOf(space.id, space.name);
    final name = await showSmileNameDialog(
      context,
      title: t.newAlbum,
      subtitle: t.inSpaceLine(shownSpace),
      confirmLabel: t.create,
      hint: t.createAlbumHint,
    );
    if (name == null) return;
    try {
      final channelId = await ChannelService().createChannel(spaceId: space.id, name: name);
      unawaited(_load());
      await navigator.push(MaterialPageRoute(builder: (_) => ChannelFeedScreen(channelId: channelId, channelName: name)));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  /// Albums whose Space the caller manages: there they may invite.
  List<ChannelWithActivity> get _invitableAlbums => [
        for (final channel in _channels ?? const <ChannelWithActivity>[])
          if (channel.spaces.any((s) => _managerSpaces.contains(s.id))) channel,
      ];

  /// "Person einladen" from the ⋮ menu (Ernst 2026-11-26): which album,
  /// then that album's invite sheet (name, QR code to scan, e-mail).
  Future<void> _invitePerson() async {
    final t = SmileTexts.of(context);
    final navigator = Navigator.of(context);
    final albums = _invitableAlbums;
    if (albums.isEmpty) return;
    final album = albums.length == 1
        ? albums.single
        : await showModalBottomSheet<ChannelWithActivity>(
            context: context,
            showDragHandle: true,
            isScrollControlled: true,
            builder: (context) => SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.s),
                      child: Text(t.invitePersonWhichAlbum, style: Theme.of(context).textTheme.titleMedium),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final channel in albums)
                            SmileObjectTile(
                              leading: albumCover(
                                channel.channelId,
                                albumNameOf(channel.channelId, channel.channelName),
                                {channel.channelId: channel},
                              ),
                              title: albumNameOf(channel.channelId, channel.channelName),
                              subtitle: channel.spaces.isEmpty ? null : t.inSpaceLine(spaceNameOf(channel.spaces.first.id, channel.spaces.first.name)),
                              onTap: () => Navigator.of(context).pop(channel),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: SmileSpacing.s),
                  ],
                ),
              ),
            ),
          );
    if (album == null || !mounted) return;
    await navigator.push(MaterialPageRoute(
      builder: (_) => AlbumInfoScreen(
        channelId: album.channelId,
        channelName: albumNameOf(album.channelId, album.channelName),
        startInvite: true,
      ),
    ));
    await _load();
  }

  Future<_ManagedSpace?> _pickSpace(List<_ManagedSpace> spaces) {
    final t = SmileTexts.of(context);
    return showModalBottomSheet<_ManagedSpace>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.s),
              child: Text(t.newAlbumWhere, style: Theme.of(context).textTheme.titleMedium),
            ),
            for (final space in spaces)
              SmileObjectTile(
                leading: objectPicture(
                  key: LocalChanges.spacePicture(space.id),
                  name: spaceNameOf(space.id, space.name),
                  serverUrl: avatarPathToUrl(space.avatarPath),
                ),
                title: spaceNameOf(space.id, space.name),
                subtitle: [t.albumCount(space.albums), t.frameCount(space.frames)].join(' · '),
                onTap: () => Navigator.of(context).pop(space),
              ),
            const SizedBox(height: SmileSpacing.s),
          ],
        ),
      ),
    );
  }

  /// "Ich wurde eingeladen": scan the QR code or type the code (2026-10-11).
  Future<void> _scanCode() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ScanCodeScreen()));
    await _load();
  }


  /// "Ich richte Smile ein": name a Space, then land on its info page,
  /// whose empty sections offer the next steps (album, Frame).
  Future<void> _setUpSpace() async {
    final t = SmileTexts.of(context);
    final navigator = Navigator.of(context);
    final name = await showSmileNameDialog(context, title: t.createSpace, confirmLabel: t.create, hint: t.createSpaceHint);
    if (name == null) return;
    try {
      final spaceId = await SpaceService().createSpace(name);
      await navigator.push(MaterialPageRoute(builder: (_) => SpaceInfoScreen(spaceId: spaceId, spaceName: name)));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }


  /// "Roman: 4 Fotos", "Du: 1 Video", "Anna: 2 Fotos, 1 Video" (in words,
  /// read out by screen readers; shown as icons via [_lastPostCounts]).
  String _lastPostLine(BuildContext context, ChannelWithActivity channel) {
    final t = SmileTexts.of(context);
    final post = channel.lastPost;
    if (post == null) return t.noPostsYet;
    final who = post.senderId == supabase.auth.currentUser?.id ? t.you : (post.senderName ?? t.someone);
    final what = [
      if (post.photos > 0) t.postPhotos(post.photos),
      if (post.videos > 0) t.postVideos(post.videos),
    ].join(', ');
    return t.lastPostBy(who, what);
  }

  /// "Du: " in front of the icon counts (2026-12-11); the plain line when
  /// nothing was sent yet.
  String _lastPostLead(BuildContext context, ChannelWithActivity channel) {
    final t = SmileTexts.of(context);
    final post = channel.lastPost;
    if (post == null) return t.noPostsYet;
    final who = post.senderId == supabase.auth.currentUser?.id ? t.you : (post.senderName ?? t.someone);
    return '${t.lastPostBy(who, '').trimRight()} ';
  }

  List<(IconData, int)>? _lastPostCounts(ChannelWithActivity channel) {
    final post = channel.lastPost;
    if (post == null) return null;
    return [
      if (post.photos > 0) (SmileIcons.picture, post.photos),
      if (post.videos > 0) (SmileIcons.recordVideo, post.videos),
    ];
  }

  String _relativeTime(DateTime time) {
    final now = DateTime.now();
    final local = time.toLocal();
    final diff = now.difference(local);
    final t = SmileTexts.of(context);
    final language = Localizations.localeOf(context).toLanguageTag();
    if (diff.inMinutes < 1) return t.timeJustNow;
    if (diff.inMinutes < 60) return t.timeMinutesAgo(diff.inMinutes);
    if (diff.inHours < 24 && now.day == local.day) return t.timeHoursAgo(diff.inHours);
    final yesterday = now.subtract(const Duration(days: 1));
    if (local.year == yesterday.year && local.month == yesterday.month && local.day == yesterday.day) {
      return t.dateYesterday;
    }
    // "Di" -- the language's short weekday, without its dot.
    if (diff.inDays < 7) return DateFormat.E(language).format(local).replaceAll('.', '');
    return DateFormat(t.dateNumericShortPattern, language).format(local);
  }

  @override
  Widget build(BuildContext context) {
    final channels = _channels;
    return Scaffold(
      appBar: AppBar(
        title: const SmileWordmark(fontSize: 20),
        actions: [
          // A slideshow of all albums, like on a Frame (2026-10-25).
          HomeSlideshowButton(albums: _channels ?? const []),
          ...smileTopBarActions(
          onPhotoSent: _load,
          primary: _managed.isEmpty ? null : SmileMenuEntry(icon: SmileIcons.add, label: SmileTexts.of(context).newAlbum, onTap: _newAlbum),
          secondary: _invitableAlbums.isEmpty
              ? null
              : SmileMenuEntry(
                  icon: SmileIcons.invite,
                  label: SmileTexts.of(context).inviteToAlbum,
                  hint: SmileTexts.of(context).invitePersonMenuHint,
                  onTap: _invitePerson,
                ),
          scanHint: SmileTexts.of(context).scanMenuHintAlbums,
          onChanged: _load,
          tipAnchors: _tipAnchors,
        ),
        ],
      ),
      body: _body(channels),
    );
  }

  Widget _body(List<ChannelWithActivity>? channels) {
    // The Space is only worth naming when there is more than one.
    final manySpaces = {
          for (final c in channels ?? const <ChannelWithActivity>[])
            if (c.spaces.isNotEmpty) c.spaces.first.id,
          ..._managerSpaces,
        }.length >
        1;
    return channels == null
          ? const Center(child: CircularProgressIndicator())
          : channels.isEmpty
              ? _FirstSteps(errorMessage: _errorMessage, onInvited: _scanCode, onSetUp: _setUpSpace)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    children: [
                      if (_errorMessage != null)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(_errorMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        ),
                      for (final channel in channels)
                        SmileObjectTile(
                          // Same cover logic as everywhere, own changes included.
                          leading: albumCover(
                            channel.channelId,
                            albumNameOf(channel.channelId, channel.channelName),
                            {channel.channelId: channel},
                            size: 52,
                          ),
                          title: albumNameOf(channel.channelId, channel.channelName),
                          // 2026-12-10: in more than one Space, the line starts
                          // with the album's Space (Space icon); binoculars
                          // only where the caller just watches (a share).
                          // The pencil for Members is gone: nearly every
                          // album had it, so it said nothing.
                          // Own Space (Admin/Co-Admin): filled coral icon,
                          // others' Spaces the grey outline (2026-12-10).
                          subtitleIcon: !channel.isMember
                              ? SmileRole.viewer.icon
                              : (manySpaces && channel.spaces.isNotEmpty
                                  ? (_managerSpaces.contains(channel.spaces.first.id) ? SmileIcons.spaceFilled : SmileIcons.space)
                                  : null),
                          subtitleLeadMine: channel.isMember &&
                              manySpaces &&
                              channel.spaces.isNotEmpty &&
                              _managerSpaces.contains(channel.spaces.first.id),
                          subtitleLead: manySpaces && channel.spaces.isNotEmpty
                              ? spaceNameOf(channel.spaces.first.id, channel.spaces.first.name)
                              : null,
                          subtitle: _lastPostLead(context, channel),
                          subtitleCounts: _lastPostCounts(channel),
                          subtitleSemantics: _lastPostLine(context, channel),
                          trailing: _ActivityMeta(
                            time: _relativeTime(channel.lastActivityAt),
                            unread: channel.unreadCount,
                          ),
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ChannelFeedScreen(
                                  channelId: channel.channelId,
                                  channelName: albumNameOf(channel.channelId, channel.channelName),
                                ),
                              ),
                            );
                            await _load();
                          },
                        ),
                    ],
                  ),
                );
  }
}

/// First start, no albums yet (decision 6, "Zwei Wege", 2026-10-05):
/// most people arrive through an invitation, a few set Smile up -- so the
/// empty album list asks which of the two applies.
class _FirstSteps extends StatelessWidget {
  const _FirstSteps({required this.errorMessage, required this.onInvited, required this.onSetUp});

  final String? errorMessage;
  final VoidCallback onInvited;
  final VoidCallback onSetUp;

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: SmileSpacing.l),
      children: [
        if (errorMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: SmileSpacing.l),
            child: Text(errorMessage!, style: TextStyle(color: theme.colorScheme.error)),
          ),
        const SizedBox(height: 64),
        const Center(child: SmileObjectIcon(icon: SmileIcons.album, size: 72, iconSize: 34)),
        const SizedBox(height: SmileSpacing.m),
        Text(
          t.firstStepsWelcome,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: SmileSpacing.s),
        Text(
          t.firstStepsQuestion,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: SmileSpacing.xl),
        SmileChoiceCard(icon: SmileIcons.news, title: t.firstStepsInvited, hint: t.firstStepsInvitedHint, onTap: onInvited),
        const SizedBox(height: SmileSpacing.m),
        SmileChoiceCard(icon: SmileIcons.space, title: t.firstStepsSetup, hint: t.firstStepsSetupHint, onTap: onSetUp),
      ],
    );
  }
}

/// Right side of an album row, WhatsApp-style: the time, and below it a
/// coral counter of others' posts not seen yet (the time turns coral too).
class _ActivityMeta extends StatelessWidget {
  const _ActivityMeta({required this.time, required this.unread});

  final String time;
  final int unread;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasUnread = unread > 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          time,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: hasUnread ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: hasUnread ? FontWeight.w600 : null,
              ),
        ),
        if (hasUnread) ...[
          const SizedBox(height: 4),
          Container(
            constraints: const BoxConstraints(minWidth: 20),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(SmileRadius.pill)),
            child: Text(
              unread > 99 ? '99+' : '$unread',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onPrimary, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ],
    );
  }
}
