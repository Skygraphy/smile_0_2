import 'dart:async';

import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../services/offline_http_client.dart';
import '../services/screen_report.dart';
import '../widgets/empty_album_guard.dart';
import '../widgets/frame_status.dart';
import '../widgets/friendly_error.dart';

import '../main.dart';
import '../services/channel_service.dart';
import '../services/membership_service.dart';
import '../services/sync_bus.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import '../services/frame_service.dart';
import 'frame_remote_screen.dart';
import '../widgets/email_dialog.dart';
import '../widgets/invite_sheet.dart';
import '../services/invite_service.dart';
import 'contacts_invite_screen.dart';
import 'invite_code_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'package:intl/intl.dart' show DateFormat;
import '../services/avatar_upload.dart';
import '../services/channel_picker_service.dart';
import '../services/object_picture_service.dart';
import '../widgets/album_covers.dart';
import 'settings_screen.dart';
import '../widgets/picture_sheet.dart';
import '../widgets/local_display.dart';
import '../services/local_changes.dart';

/// The album's info page, WhatsApp-group-info style (decision 5,
/// 2026-10-05): big icon + name (tap to rename), quick actions, then
/// Personen, Shared with, Läuft auf, and Leave/Delete last.
///
/// Behind it are the two symmetric invite mechanisms (see
/// migrations/0031_architecture_reset.sql): inviting a person grants
/// posting rights (channel_membership_requests); sharing with a Space
/// grants view-only access (channel_share_requests). Only the album's
/// managers -- its home Space's Admin and Co-Admins ("SCO" in code) --
/// may invite, remove, decide requests, rename or delete; RLS enforces
/// the same server-side on every write, the UI only hides what can't work.
class AlbumInfoScreen extends StatefulWidget implements FeedbackScreenLabel {
  AlbumInfoScreen({
    super.key,
    required this.channelId,
    required this.channelName,
    this.onRenamed,
    this.offerFrames = false,
    this.startInvite = false,
    MembershipService? membershipService,
    ChannelService? channelService,
  })  : membershipService = membershipService ?? MembershipService(),
        channelService = channelService ?? ChannelService();

  final String channelId;
  final String channelName;

  /// "Screenshot melden": where it happened (Verwaltung only).
  @override
  String get feedbackLabel => 'Album-Info „$channelName“';
  final ValueChanged<String>? onRenamed;

  /// Opened from "X hat ein Album angelegt" (migrations/0109): ask at once
  /// which Frame(s) it should go on.
  final bool offerFrames;

  /// Opened from "Person einladen" in the Alben tab's ⋮ menu (2026-11-26):
  /// the invite sheet (name, QR code, e-mail) opens at once.
  final bool startInvite;
  final MembershipService membershipService;
  final ChannelService channelService;

  @override
  State<AlbumInfoScreen> createState() => _AlbumInfoScreenState();
}

class _AlbumInfoScreenState extends State<AlbumInfoScreen> with SyncReload {
  ChannelRoster? _roster;
  MyInvitesInbox? _inbox;
  List<FrameShowing> _frames = const [];
  /// Frames it could be put on ("Auf Frame zeigen", 2026-10-11).
  List<({String frameId, String frameName, String? avatarPath, String spaceName})> _possibleFrames = const [];
  bool _managesFrames = false;
  /// Sent links that still count ("Offene Links", 2026-12-11).
  List<OpenInviteLink> _links = const [];

  /// For an album creator (not Admin / Co-Admin): who is already in the
  /// Space -- everyone else can only be proposed (migrations/0111).
  Set<String>? _anchored;
  Map<String, ChannelWithActivity> _covers = const {};

  /// Photos and videos in the album, the caller's hidden ones left out (2026-12-10).
  ({int photos, int videos})? _counts;
  late String _name = widget.channelName;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.albumInfo);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offer(context, TipId.inviteWays);
    });
    unawaited(_loadFromPhoneThenServer());
  }

  @override
  Future<void> onSync() async {
    if (await closeIfGone(context, table: 'channels', id: widget.channelId)) return;
    await _load();
  }

  /// What it showed last, at once from the phone -- then from the server
  /// (2026-10-12: every info page opened with a spinner first).
  Future<void> _loadFromPhoneThenServer() async {
    await OfflineCachingClient.fromPhone(_load);
    await _load();
  }

  Future<void> _load() async {
    unawaited(loadAlbumCovers().then((c) {
      if (mounted) setState(() => _covers = c);
    }));
    unawaited(_loadCounts());
    try {
      final roster = await widget.membershipService.listChannelMembers(widget.channelId);
      if (roster.callerIsSco) unawaited(_loadLinks());
      if (roster.callerIsSco && !roster.callerManagesSpace) {
        unawaited(widget.membershipService.anchoredPeople(widget.channelId).then((a) {
          if (mounted) setState(() => _anchored = a);
        }, onError: (Object _) {}));
      }
      // Only a manager may list this album's requests (list-my-invites
      // rejects anyone else) -- skip the call instead of surfacing an
      // expected 403 as an error.
      final results = await Future.wait<dynamic>([
        if (roster.callerIsSco) widget.membershipService.listMyInvites(channelId: widget.channelId),
        widget.channelService.listFramesShowing(widget.channelId),
        // Best effort -- without it there is just no quick way onto a Frame.
        FrameService()
            .listFramesForAlbum(widget.channelId)
            .catchError((Object _) => <({String frameId, String frameName, String? avatarPath, String spaceName})>[]),
        supabase.from('channels').select('name').eq('id', widget.channelId).maybeSingle(),
      ]);
      // Whether the caller manages any Frame at all -- then "Auf Frame
      // zeigen" explains why an album of another Space can't go there yet.
      unawaited(FrameService().listMyFrames().then((frames) {
        if (mounted && frames.isNotEmpty != _managesFrames) setState(() => _managesFrames = frames.isNotEmpty);
      }).catchError((Object _) {}));
      if (!mounted) return;
      final row = results.last as Map<String, dynamic>?;
      setState(() {
        _roster = roster;
        _inbox = roster.callerIsSco ? results.first as MyInvitesInbox : null;
        _frames = results[results.length - 3] as List<FrameShowing>;
        _possibleFrames = results[results.length - 2]
            as List<({String frameId, String frameName, String? avatarPath, String spaceName})>;
        if (row != null) _name = row['name'] as String;
        _errorMessage = null;
      });
      if (widget.startInvite && !_inviteStarted && roster.callerIsSco) {
        _inviteStarted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_inviteMember());
        });
      }
      if (widget.offerFrames && !_framesOffered && _addableFrames.isNotEmpty) {
        _framesOffered = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_offerFrames());
        });
      }
    } catch (e) {
      if (CacheMissException.isIn(e)) return;
      if (!mounted) return;
      // No longer in it (left just now, or removed meanwhile): nothing to
      // show here any more -- back home, no message (2026-10-22, test suite
      // find 29).
      if (e is MembershipServiceException && e.code == 'not_a_channel_member') {
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }
      // Something already shows: it stays, quietly (2026-11-26).
      if (_roster != null) return;
      setState(() => _errorMessage = SmileTexts.of(context).albumInfoLoadError(errorReason(context, e)));
    }
  }

  /// Runs [action], reloads, and shows a readable error instead of an
  /// unhandled exception if it fails.
  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } on ChannelRequestException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = SmileTexts.of(context).actionFailed(errorReason(context, e)));
    }
  }

  Future<void> _showFrameActions(FrameShowing frame) async {
    final t = SmileTexts.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: objectPicture(
                key: LocalChanges.framePicture(frame.frameId),
                name: frameNameOf(frame.frameId, frame.frameName),
                serverUrl: avatarPathToUrl(frame.avatarPath),
                size: 36,
              ),
              title: Text(frameNameOf(frame.frameId, frame.frameName)),
            ),
            if (_frameShows(frame) != widget.channelId)
              SmileActionRow(
                icon: SmileIcons.play,
                label: t.showHereNow,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showHereNow(frame);
                },
              ),
            SmileActionRow(
              icon: SmileIcons.frame,
              label: t.openFrame,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _openFrame(frame.frameId);
              },
            ),
            SmileActionRow(
              icon: SmileIcons.close,
              label: t.removeFromFrame,
              destructive: true,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _removeFromFrame(frame.frameId);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Exactly this album, no round, not all albums in turn.
  bool _showsJustThis(FrameShowing frame) =>
      _frameShows(frame) == widget.channelId &&
      framePlaysLabel(SmileTexts.of(context), contentMode: frame.contentMode, playingRound: frame.playingRound) == null;

  /// "Hier jetzt zeigen": the Frame switches to this album (migrations/0069).
  Future<void> _showHereNow(FrameShowing frame) async {
    final messenger = ScaffoldMessenger.of(context);
    final t = SmileTexts.of(context);
    if (!await confirmAlbumOnFrame(context, channelId: widget.channelId, albumName: _shownName, frameName: frame.frameName)) return;
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbum(frame.frameId): widget.channelId},
      commit: () => FrameService().showChannelNow(frameId: frame.frameId, channelId: widget.channelId),
      affects: tablesChanged({'frames'}, channelIds: {widget.channelId}),
    );
    if (saved) {
      messenger.showSnackBar(SnackBar(content: SmileNamedText(t.frameSwitched(frameNameOf(frame.frameId, frame.frameName), _shownName), names: [frameNameOf(frame.frameId, frame.frameName), _shownName])));
      if (mounted) await _load();
    }
  }

  String get _shownName => albumNameOf(widget.channelId, _name);

  /// Frames it isn't on yet but could be.
  List<({String frameId, String frameName, String? avatarPath, String spaceName})> get _addableFrames {
    final on = _visibleFrames.map((f) => f.frameId).toSet();
    return _possibleFrames.where((f) => !on.contains(f.frameId)).toList();
  }

  bool _framesOffered = false;
  bool _inviteStarted = false;

  /// "Auf welchem Frame zeigen?" (2026-11-19): after someone with "Darf
  /// Alben anlegen" made this album, the manager ticks the Frame(s). It is
  /// only added -- what a Frame shows right now does not change.
  Future<void> _offerFrames() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final frames = _addableFrames;
    final picked = <String>{for (final f in frames) f.frameId};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.offerFramesTitle, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: SmileSpacing.s),
                for (final f in frames)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: picked.contains(f.frameId),
                    onChanged: (v) => setSheet(() => v == true ? picked.add(f.frameId) : picked.remove(f.frameId)),
                    title: Text(frameNameOf(f.frameId, f.frameName)),
                    subtitle: Text(f.spaceName),
                    secondary: objectPicture(
                      key: LocalChanges.framePicture(f.frameId),
                      name: frameNameOf(f.frameId, f.frameName),
                      serverUrl: avatarPathToUrl(f.avatarPath),
                      size: 36,
                    ),
                  ),
                const SizedBox(height: SmileSpacing.s),
                Text(t.offerFramesHint, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: SmileSpacing.m),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(t.notNow)),
                    const SizedBox(width: SmileSpacing.s),
                    FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(t.offerFramesAction)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true || picked.isEmpty) return;
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: () async {
        for (final id in picked) {
          await FrameService().assignChannel(frameId: id, channelId: widget.channelId);
        }
      },
      affects: tablesChanged({'frames', 'frame_channels'}, channelIds: {widget.channelId}),
    );
    if (saved) {
      final names = [for (final f in frames) if (picked.contains(f.frameId)) frameNameOf(f.frameId, f.frameName)];
      messenger.showSnackBar(SnackBar(content: Text(t.offerFramesDone(_shownName, names.join(', ')))));
      if (mounted) await _load();
    }
  }

  /// "Auf Frame zeigen" at the top (2026-10-14): one tap and the album runs
  /// on the Frame -- put on it first if needed; with several Frames, which
  /// one first. An album no Frame of the caller may show (another Space,
  /// not shared) says how it can.
  Future<void> _quickShowOnFrame(String? homeSpace) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final candidates = [
      for (final f in _visibleFrames) (frameId: f.frameId, frameName: f.frameName, avatarPath: f.avatarPath, onIt: true),
      for (final f in _addableFrames) (frameId: f.frameId, frameName: f.frameName, avatarPath: f.avatarPath, onIt: false),
    ];
    if (candidates.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t.showOnFrame),
          content: SmileNamedText(t.frameOtherSpaceHint(_shownName, homeSpace ?? ''), names: [_shownName, homeSpace]),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.close))],
        ),
      );
      return;
    }
    final frame = candidates.length == 1
        ? candidates.single
        : await showDialog<({String frameId, String frameName, String? avatarPath, bool onIt})>(
            context: context,
            builder: (context) => SimpleDialog(
              title: Text(t.pickFrame),
              children: [
                for (final f in candidates)
                  SimpleDialogOption(
                    onPressed: () => Navigator.of(context).pop(f),
                    child: Row(
                      children: [
                        objectPicture(
                          key: LocalChanges.framePicture(f.frameId),
                          name: frameNameOf(f.frameId, f.frameName),
                          serverUrl: avatarPathToUrl(f.avatarPath),
                          size: 32,
                        ),
                        const SizedBox(width: SmileSpacing.m),
                        Expanded(child: Text(frameNameOf(f.frameId, f.frameName))),
                      ],
                    ),
                  ),
              ],
            ),
          );
    if (frame == null || !mounted) return;
    if (!await confirmAlbumOnFrame(context,
        channelId: widget.channelId, albumName: _shownName, frameName: frameNameOf(frame.frameId, frame.frameName))) {
      return;
    }
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbum(frame.frameId): widget.channelId},
      commit: () async {
        if (!frame.onIt) await FrameService().assignChannel(frameId: frame.frameId, channelId: widget.channelId);
        await FrameService().showChannelNow(frameId: frame.frameId, channelId: widget.channelId);
      },
      affects: tablesChanged({'frames', 'frame_channels'}, channelIds: {widget.channelId}),
    );
    if (saved) {
      messenger.showSnackBar(SnackBar(content: SmileNamedText(t.frameSwitched(frameNameOf(frame.frameId, frame.frameName), _shownName), names: [frameNameOf(frame.frameId, frame.frameName), _shownName])));
      if (mounted) await _load();
    }
  }

  /// Frames still showing this album -- one it was just taken off is gone
  /// at once.
  List<FrameShowing> get _visibleFrames => _frames
      .where((f) => !LocalChanges.instance.flag(LocalChanges.frameAlbumRemoved(f.frameId, widget.channelId)))
      .toList();

  /// The album a Frame shows right now, an own switch included.
  String? _frameShows(FrameShowing frame) =>
      LocalChanges.instance.text(LocalChanges.frameAlbum(frame.frameId)) ?? frame.currentChannelId;

  /// The Frame's remote control (2026-10-11).
  Future<void> _openFrame(String frameId) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FrameRemoteScreen(frameId: frameId)));
    if (mounted) await _load();
  }

  Future<void> _removeFromFrame(String frameId) async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.removeFromFrameTitle(_shownName),
      message: t.removeFromFrameMessage,
      names: [_shownName],
      confirmLabel: t.actionRemove,
      destructive: true,
    );
    if (!confirmed) return;
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbumRemoved(frameId, widget.channelId): true},
      commit: () => FrameService().unassignChannel(frameId: frameId, channelId: widget.channelId),
      affects: tablesChanged({'frame_channels', 'frames'}, channelIds: {widget.channelId}),
    );
    if (saved && mounted) await _load();
  }

  Future<void> _changePicture() async {
    final changed = await changeObjectPicture(
      context,
      kind: ObjectKind.album,
      id: widget.channelId,
      name: _shownName,
      hasCustomPicture: _covers[widget.channelId]?.coverCustom ?? false,
    );
    if (changed) await _load();
  }

  /// ⋮ (2026-10-16): what one may do with this album, in one place.
  Widget _menu(SmileTexts t, ChannelRoster roster) {
    final isManager = roster.callerIsSco;
    PopupMenuItem<VoidCallback> item(IconData icon, String label, VoidCallback onTap) => PopupMenuItem(
          value: onTap,
          child: Row(children: [Icon(icon, size: 20), const SizedBox(width: SmileSpacing.m), Text(label)]),
        );
    final onFrame = _visibleFrames.isNotEmpty || _addableFrames.isNotEmpty || _managesFrames;
    final items = <PopupMenuItem<VoidCallback>>[
      if (isManager) item(SmileIcons.member, t.renameAlbum, _rename),
      if (isManager) item(SmileIcons.picture, t.changeObjectPicture, _changePicture),
      if (isManager) item(SmileIcons.invite, t.inviteToAlbum, _inviteMember),
      if (isManager && roster.callerManagesSpace) item(SmileIcons.share, t.shareWithSpace, _inviteShare),
      if (onFrame) item(SmileIcons.frame, t.showOnFrame, () => _quickShowOnFrame(roster.homeSpaceName)),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<VoidCallback>(
      icon: const Icon(SmileIcons.more),
      tooltip: t.moreOptions,
      onSelected: (action) => action(),
      itemBuilder: (context) => items,
    );
  }

  Future<void> _rename() async {
    final t = SmileTexts.of(context);
    final name = await showSmileNameDialog(context, title: t.renameAlbum, confirmLabel: t.save, initialValue: _shownName);
    if (name == null) return;
    // Shows at once everywhere (LocalChanges, 2026-10-09).
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.albumName(widget.channelId): name},
      commit: () => widget.channelService.renameChannel(channelId: widget.channelId, name: name),
      affects: tablesChanged({'channels'}, channelIds: {widget.channelId}),
    );
    if (!saved || !mounted) return;
    setState(() => _name = name);
    widget.onRenamed?.call(name);
  }

  /// Three ways ("Einladen vereinfachen", 2026-12-11): search (known people
  /// and contacts with Smile), a personal link to send, or a QR code.
  Future<void> _inviteMember() async {
    unawaited(Tips.markUsed(TipId.inviteWays));
    final t = SmileTexts.of(context);
    final inAlbum = {for (final m in _roster?.members ?? const <ChannelMember>[]) m.userId};
    final anchored = _anchored;
    await showInviteSheet(
      context,
      title: t.inviteToNamed(_shownName),
      people: InviteService().knownPeople(),
      whyNot: (p) => inAlbum.contains(p.userId) ? t.alreadyInAlbum : null,
      // Album creator: someone not yet in the Space is only proposed.
      subtitle: anchored == null ? null : (p) => anchored.contains(p.userId) ? null : t.proposeOnlyHint,
      onPerson: (person) => _invitePerson(
        person,
        () => widget.membershipService.inviteMember(channelId: widget.channelId, userId: person.userId),
      ),
      simple: true,
      onShowQr: () => _showCode(InviteKind.albumMember, t.inviteToNamed(_shownName), t.qrScanHint),
      onShareCode: _sendLink,
    );
  }

  /// Sharing goes to someone who manages a Space; they pick which one.
  Future<void> _inviteShare() async {
    final t = SmileTexts.of(context);
    await showInviteSheet(
      context,
      title: t.shareWithSpace,
      people: InviteService().knownPeople(),
      whyNot: (p) => p.managesASpace ? null : t.managesNoSpace,
      subtitle: (_) => t.managesASpace,
      onPerson: (person) => _invitePerson(
        person,
        () => widget.membershipService.inviteShare(channelId: widget.channelId, userId: person.userId),
      ),
      onContacts: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ContactsInviteScreen(
          title: t.shareWithSpace,
          whyNot: (p) => p.managesASpace ? null : t.managesNoSpace,
          onPerson: (person) => _invitePerson(
            person,
            () => widget.membershipService.inviteShare(channelId: widget.channelId, userId: person.userId),
          ),
          message: () async => t.inviteMessageShare(
              _shownName, (await InviteService().createCode(InviteKind.albumShare, widget.channelId)).messageLink),
        ),
      )),
      onShowQr: () => _showCode(InviteKind.albumShare, t.shareWithSpace, t.qrScanHint),
      onShareCode: () => _shareCode(InviteKind.albumShare, (name, code) => t.inviteMessageShare(name, code)),
      onEmail: _inviteShareByEmail,
    );
  }

  /// "Link schicken" (2026-12-11): first for whom -- one person (in at
  /// once) or a group like the family chat (each one confirmed).
  Future<void> _sendLink() async {
    final t = SmileTexts.of(context);
    final group = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.s),
              child: Text(t.linkForWhom, style: Theme.of(context).textTheme.titleMedium),
            ),
            SmileActionRow(
              icon: SmileIcons.person,
              label: t.linkForOne,
              hint: t.linkForOneHint,
              onTap: () => Navigator.of(context).pop(false),
            ),
            SmileActionRow(
              icon: SmileIcons.group,
              label: t.linkForGroup,
              hint: t.linkForGroupHint,
              onTap: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: SmileSpacing.m),
          ],
        ),
      ),
    );
    if (group == null || !mounted) return;
    await _shareCode(InviteKind.albumMember, (name, code) => t.inviteMessageMember(name, code),
        personal: true, group: group);
    unawaited(_loadLinks());
  }

  /// "QR-Code zeigen": in person, in at once.
  Future<void> _showCode(InviteKind kind, String title, String hint) => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InviteCodeScreen(kind: kind, targetId: widget.channelId, title: title, hint: hint),
        ),
      );

  /// "Einladungslink teilen": the code as a message (WhatsApp, SMS, ...);
  /// whoever types it in still needs an admin's yes -- unless [personal]
  /// ("Link schicken", 2026-12-11): a link for one person, in at once.
  Future<void> _shareCode(InviteKind kind, String Function(String name, String code) message,
      {bool personal = false, bool group = false}) async {
    final t = SmileTexts.of(context);
    try {
      final code = await InviteService().createCode(kind, widget.channelId, personal: personal, group: group);
      // A link first (2026-10-17) -- it works with and without Smile -- and
      // the code as a fallback.
      await SharePlus.instance.share(
        ShareParams(text: '${message(_shownName, code.messageLink)}\n\n${t.inviteMessageCodeFallback(code.pretty)}'),
      );
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReasonIn(t, e)));
    }
  }

  /// By name: the invite goes out, a short note says so.
  Future<void> _invitePerson(KnownPerson person, Future<Object?> Function() invite) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final status = await invite();
      // Album creator, someone new: the Space's managers decide (0111).
      messenger.showSnackBar(SnackBar(
        content: Text(status == 'proposed' ? t.proposedTo(person.name) : t.inviteSentTo(person.name)),
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e is ChannelRequestException ? e.message : t.actionFailed(errorReasonIn(t, e)));
    }
  }

  Future<void> _inviteShareByEmail() async {
    final t = SmileTexts.of(context);
    final email = await showDialog<String>(
      context: context,
      builder: (context) => EmailDialog(
        title: t.shareWithSpace,
        explanation: t.shareWithSpaceHint,
        confirmLabel: t.actionInvite,
      ),
    );
    if (email == null || email.trim().isEmpty) return;
    await _run(() => widget.membershipService.inviteShare(channelId: widget.channelId, email: email.trim()));
  }

  Future<void> _removeMember(ChannelMember member) async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.removePersonTitle(member.label),
      message: t.removePersonMessage,
      confirmLabel: t.actionRemove,
      destructive: true,
    );
    if (!confirmed) return;
    await _run(() => widget.membershipService.removeMember(channelId: widget.channelId, userId: member.userId));
  }

  /// The album's own side ending a share (decision 2026-09-29) -- the
  /// viewing household is notified server-side (notify-event).
  Future<void> _endShare(SharedSpaceRef space) async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.endShareTitle(space.name),
      message: t.endShareMessage(space.name, _shownName),
      names: [space.name, _shownName],
      confirmLabel: t.endShare,
      destructive: true,
    );
    if (!confirmed) return;
    await _run(() => widget.membershipService.revokeShare(channelId: widget.channelId, spaceId: space.id));
  }

  Future<void> _leave() async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: '${t.leaveAlbum}?',
      message: t.leaveAlbumMessage,
      confirmLabel: t.actionLeave,
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await widget.membershipService.leaveChannel(widget.channelId);
      // The feed underneath is no longer accessible -- straight back home.
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  /// A shared-in album of someone else out of one of the caller's Spaces
  /// in one step (2026-10-27, Ernst): the share ends -- and with it the
  /// album on that Space's Frames (migrations/0044) -- and, when it was the
  /// last way in, the membership too. The album stays with its owner.
  Future<void> _removeFromSpace(SharedSpaceRef space, String owner, {required bool leaveToo}) async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.removeFromSpaceTitle(_shownName, space.name),
      message: t.removeFromSpaceMessage(owner, space.name),
      names: [_shownName, space.name, owner],
      confirmLabel: t.actionRemove,
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await widget.membershipService.revokeShare(channelId: widget.channelId, spaceId: space.id);
      if (leaveToo) await widget.membershipService.leaveChannel(widget.channelId);
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  Future<void> _delete() async {
    final t = SmileTexts.of(context);
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.deleteAlbumTitle(_shownName),
      message: t.deleteAlbumMessage,
      names: [_shownName],
      confirmLabel: t.actionDelete,
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await widget.channelService.deleteChannel(widget.channelId);
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReason(context, e)));
    }
  }

  /// Tapping a removable person offers "Aus dem Album entfernen" in a
  /// bottom sheet, WhatsApp-style, instead of a permanent X on every row.
  /// Every person opens a card (2026-10-16: most rows did nothing): who,
  /// which role and what it means -- and what one may do here.
  Future<void> _showMemberActions(ChannelMember member, SmileRole role, {required bool removable, required bool isMe}) async {
    final t = SmileTexts.of(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final hint = switch (role) {
      SmileRole.admin => t.roleAdminHint,
      SmileRole.coAdmin => t.roleCoAdminHint,
      SmileRole.viewer => t.roleViewerHint,
      _ => t.roleMemberHint,
    };
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SmileAvatar(name: member.label, avatarUrl: member.avatarUrl, size: 72),
            const SizedBox(height: SmileSpacing.s),
            Text(isMe ? t.you : member.label, style: Theme.of(sheetContext).textTheme.titleMedium),
            const SizedBox(height: SmileSpacing.s),
            SmileRoleBadge(role: role),
            Padding(
              padding: const EdgeInsets.fromLTRB(SmileSpacing.xl, SmileSpacing.s, SmileSpacing.xl, SmileSpacing.m),
              child: Text(hint, textAlign: TextAlign.center, style: TextStyle(color: muted)),
            ),
            if (isMe)
              SmileActionRow(
                icon: SmileIcons.person,
                label: t.editProfile,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen()));
                },
              ),
            if (removable)
              SmileActionRow(
                icon: SmileIcons.remove,
                label: t.removeFromAlbum,
                destructive: true,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _removeMember(member);
                },
              ),
            const SizedBox(height: SmileSpacing.s),
          ],
        ),
      ),
    );
  }

  Future<void> _showShareActions(SharedSpaceRef space, {required bool canEnd}) async {
    final t = SmileTexts.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: objectPicture(
                key: LocalChanges.spacePicture(space.id),
                name: spaceNameOf(space.id, space.name),
                serverUrl: space.avatarUrl,
                size: 36,
              ),
              title: Text(spaceNameOf(space.id, space.name)),
              subtitle: Text(t.sharedSpaceHint),
            ),
            if (canEnd)
            SmileActionRow(
              icon: SmileIcons.shared,
              label: t.endShare,
              destructive: true,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _endShare(space);
              },
            ),
          ],
        ),
      ),
    );
  }

  SmileRole _roleOf(ChannelMember member, ChannelRoster roster) {
    if (member.userId == roster.administratorUserId) return SmileRole.admin;
    if (roster.coAdminUserIds.contains(member.userId)) return SmileRole.coAdmin;
    return SmileRole.member;
  }

  Widget _decideButtons({required VoidCallback onAccept, required VoidCallback onDecline}) {
    final t = SmileTexts.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(SmileIcons.accept, color: Theme.of(context).colorScheme.primary),
          tooltip: t.actionAccept,
          onPressed: onAccept,
        ),
        IconButton(icon: const Icon(SmileIcons.close), tooltip: t.actionDecline, onPressed: onDecline),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final roster = _roster;
    final currentUserId = supabase.auth.currentUser?.id;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(SmileIcons.back), onPressed: () => Navigator.of(context).maybePop()),
        actions: [if (roster != null) _menu(t, roster)],
      ),
      // What is already known shows at once; the rest loads below
      // (2026-12-12: it was a spinner on black).
      body: roster == null
          ? ListView(
              padding: SmileReadableWidth.padding(context),
              children: [
                SmileInfoHeader(
                  icon: SmileIcons.album,
                  leading: albumCover(widget.channelId, _shownName, _covers, size: 80),
                  title: _shownName,
                ),
                if (_errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.all(SmileSpacing.l),
                    child: Text(_errorMessage!, textAlign: TextAlign.center),
                  )
                else
                  const SmileSkeletonSection(),
              ],
            )
          : RefreshIndicator(onRefresh: _load, child: _buildBody(context, t, roster, currentUserId)),
    );
  }

  /// "Offene Links" (2026-12-11): best effort -- without it the section
  /// just doesn't show.
  Future<void> _loadLinks() async {
    try {
      final links = await InviteService().openLinks(widget.channelId);
      if (mounted) setState(() => _links = links);
    } catch (_) {}
  }

  Future<void> _withdrawLink(OpenInviteLink link) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _links = [for (final l in _links) if (l.id != link.id) l]);
    try {
      await InviteService().withdrawLink(link.id);
      messenger.showSnackBar(SnackBar(content: Text(t.linkWithdrawn)));
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReasonIn(t, e)));
    }
    await _loadLinks();
  }

  Widget _openLinksSection(SmileTexts t) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    return SmileInfoSection(
      title: t.openLinks,
      children: [
        for (final link in _links)
          SmileObjectTile(
            leading: SizedBox(
              width: 40,
              child: Icon(link.group ? SmileIcons.group : SmileIcons.person,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            title: link.group ? t.openLinkGroup : t.openLinkPersonal,
            subtitle: [
              if (link.group)
                link.waiting > 0
                    ? t.openLinkWaiting(link.waiting)
                    : link.joined > 0
                        ? t.openLinkJoined(link.joined)
                        : t.openLinkNobodyYet
              else
                t.openLinkNotOpened,
              t.openLinkUntil(DateFormat.MMMd(locale).format(link.expiresAt)),
              if (!link.mine && link.createdByName != null) t.openLinkBy(link.createdByName!),
            ].join(' · '),
            subtitleMaxLines: 2,
            trailing: TextButton(onPressed: () => _withdrawLink(link), child: Text(t.withdrawLink)),
          ),
      ],
    );
  }

  Future<void> _loadCounts() async {
    try {
      final userId = supabase.auth.currentUser?.id;
      final results = await Future.wait<dynamic>([
        supabase.from('media_items').select('id, media_type').eq('channel_id', widget.channelId).eq('processing_status', 'ready'),
        if (userId != null) supabase.from('media_item_hides').select('media_item_id').eq('user_id', userId),
      ]);
      final hidden = results.length > 1
          ? {for (final r in (results[1] as List).cast<Map<String, dynamic>>()) r['media_item_id'] as String}
          : const <String>{};
      var photos = 0, videos = 0;
      for (final r in (results[0] as List).cast<Map<String, dynamic>>()) {
        if (hidden.contains(r['id'])) continue;
        if (r['media_type'] == 'video') {
          videos++;
        } else {
          photos++;
        }
      }
      if (mounted) setState(() => _counts = (photos: photos, videos: videos));
    } catch (_) {
      // Without it the line just stays away.
    }
  }

  Widget _buildBody(BuildContext context, SmileTexts t, ChannelRoster roster, String? currentUserId) {
    final isManager = roster.callerIsSco;
    final isMember = roster.members.any((m) => m.userId == currentUserId);
    final inbox = _inbox;
    bool isInvite(ChannelRequest r) => r.direction == RequestDirection.invite;
    final membershipRequestsToDecide = (inbox?.membershipRequests ?? []).where((r) => !isInvite(r)).toList();
    final pendingMembershipInvites = (inbox?.membershipRequests ?? []).where(isInvite).toList();
    final shareRequestsToDecide = (inbox?.shareRequests ?? []).where((r) => !isInvite(r)).toList();
    final pendingShareInvites = (inbox?.shareRequests ?? []).where(isInvite).toList();
    final homeSpace = roster.homeSpaceName;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    // Someone else's album, shared into Spaces the caller manages.
    final myShares = isManager ? const <SharedSpaceRef>[] : roster.sharedSpaces.where((s) => s.callerManages).toList();
    final owner = roster.administratorName ?? homeSpace ?? '';

    return ListView(
      padding: SmileReadableWidth.padding(context),
      children: [
        SmileInfoHeader(
          icon: SmileIcons.album,
          leading: SmileEditablePicture(
            tooltip: t.changeObjectPicture,
            onEdit: isManager ? _changePicture : null,
            child: albumCover(widget.channelId, _shownName, _covers, size: 80),
          ),
          title: _shownName,
          // Own Space (Admin/Co-Admin): filled coral icon, like the album list.
          subtitleIcon: roster.callerManagesSpace ? SmileIcons.spaceFilled : SmileIcons.space,
          subtitleMine: roster.callerManagesSpace,
          subtitle: [
            if (homeSpace != null) t.albumInSpace(homeSpace),
            t.personCount(roster.members.length),
          ].join(' · '),
          secondLine: switch (_counts) {
            null => null,
            (photos: 0, videos: 0) => t.albumEmptyCount,
            final c => [
                if (c.photos > 0) t.albumPhotoCount(c.photos),
                if (c.videos > 0) t.albumVideoCount(c.videos),
              ].join(' · '),
          },
          onRename: isManager ? _rename : null,
          renameTooltip: t.renameAlbum,
        ),
        if (myShares.isNotEmpty && homeSpace != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(SmileSpacing.l, SmileSpacing.s, SmileSpacing.l, 0),
            child: Container(
              padding: const EdgeInsets.all(SmileSpacing.m),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(SmileRadius.m),
              ),
              child: Text(
                t.sharedAlbumOwnedBy(owner, homeSpace, myShares.map((s) => s.name).join(', ')),
                style: TextStyle(color: muted, fontSize: 13, height: 1.45),
              ),
            ),
          ),
        if (isManager)
          SmileQuickActions(actions: [
            SmileQuickAction(icon: SmileIcons.invite, label: t.inviteToAlbum, onTap: _inviteMember),
            if (roster.callerManagesSpace) SmileQuickAction(icon: SmileIcons.share, label: t.actionShare, onTap: _inviteShare),
          ]),
        // One tap onto a Frame (2026-10-14). An album none of the caller's
        // Frames may show (another Space, not shared in) gets the reason
        // instead of a button that only explains (2026-12-10).
        if (_visibleFrames.isEmpty && _addableFrames.isEmpty && _managesFrames && homeSpace != null && !roster.callerManagesSpace)
          Padding(
            padding: const EdgeInsets.fromLTRB(SmileSpacing.l, SmileSpacing.m, SmileSpacing.l, 0),
            child: Container(
              padding: const EdgeInsets.all(SmileSpacing.m),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(SmileRadius.m),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(SmileIcons.frame, size: 20, color: muted),
                  const SizedBox(width: SmileSpacing.s),
                  Expanded(
                    child: SmileNamedText(
                      t.albumFrameOtherSpace(homeSpace),
                      names: [homeSpace],
                      style: TextStyle(color: muted, fontSize: 13.5, height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (_visibleFrames.isNotEmpty || _addableFrames.isNotEmpty || _managesFrames)
          Padding(
            padding: const EdgeInsets.fromLTRB(SmileSpacing.l, SmileSpacing.m, SmileSpacing.l, 0),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(SmileIcons.frame),
                label: Text(t.showOnFrame),
                onPressed: () => _quickShowOnFrame(homeSpace),
              ),
            ),
          ),
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(_errorMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),

        // --- Personen ---------------------------------------------------
        SmileInfoSection(
          title: t.personCount(roster.members.length),
          children: [
            for (final member in roster.members)
              Builder(builder: (context) {
                final isMe = member.userId == currentUserId;
                // Nobody but the Admin themselves may remove the Admin --
                // not even a Co-Admin (migrations/0045).
                final removable = isManager && !isMe && member.userId != roster.administratorUserId;
                return SmileObjectTile(
                  leading: SmileAvatar(name: member.label, avatarUrl: member.avatarUrl, size: 40),
                  title: isMe ? t.you : member.label,
                  trailing: SmileRoleBadge(role: _roleOf(member, roster)),
                  onTap: () => _showMemberActions(member, _roleOf(member, roster), removable: removable, isMe: isMe),
                );
              }),
            for (final request in membershipRequestsToDecide)
              SmileObjectTile(
                leading: SmileAvatar(name: request.counterpartLabel, avatarUrl: request.counterpartAvatarUrl, size: 40),
                title: request.counterpartLabel,
                subtitle: t.wantsToJoin,
                subtitleMaxLines: 3,
                trailing: _decideButtons(
                  onAccept: () => _run(() => widget.membershipService.decideMembershipRequest(request.id, accept: true)),
                  onDecline: () =>
                      _run(() => widget.membershipService.decideMembershipRequest(request.id, accept: false)),
                ),
              ),
            for (final request in pendingMembershipInvites)
              SmileObjectTile(
                leading: SmileAvatar(name: request.counterpartLabel, avatarUrl: request.counterpartAvatarUrl, size: 40),
                title: request.counterpartLabel,
                subtitleIcon: SmileIcons.pending,
                subtitle: t.invitedWaiting,
                subtitleMaxLines: 2,
                trailing: IconButton(
                  icon: Icon(SmileIcons.close, color: muted),
                  tooltip: t.actionWithdraw,
                  onPressed: () => _run(() => widget.membershipService.withdrawMembershipRequest(request.id)),
                ),
              ),
            if (isManager) SmileActionRow(icon: SmileIcons.invite, label: t.inviteToAlbum, onTap: _inviteMember),
          ],
        ),

        // --- Offene Links (2026-12-11) ----------------------------------
        if (isManager && _links.isNotEmpty) _openLinksSection(t),

        // --- Shared with ------------------------------------------------
        if (isManager || roster.sharedSpaces.isNotEmpty)
          SmileInfoSection(
            title: t.sharedWith,
            children: [
              if (roster.sharedSpaces.isEmpty && shareRequestsToDecide.isEmpty && pendingShareInvites.isEmpty)
                SmileSectionHint(icon: SmileIcons.shared, text: t.notSharedYet),
              for (final space in roster.sharedSpaces)
                SmileObjectTile(
                  leading: objectPicture(
                    key: LocalChanges.spacePicture(space.id),
                    name: spaceNameOf(space.id, space.name),
                    serverUrl: space.avatarUrl,
                    size: 40,
                  ),
                  title: spaceNameOf(space.id, space.name),
                  subtitleIcon: SmileIcons.viewer,
                  subtitle: t.sharedViewOnly,
                  onTap: () => _showShareActions(space, canEnd: isManager),
                ),
              for (final request in shareRequestsToDecide)
                SmileObjectTile(
                  leading: SmileAvatar(name: request.counterpartLabel, avatarUrl: request.counterpartAvatarUrl, size: 40),
                  title: request.counterpartLabel,
                  subtitle: t.wantsToShare,
                  subtitleMaxLines: 3,
                  trailing: _decideButtons(
                    onAccept: () => _run(() => widget.membershipService.decideShareRequest(request.id, accept: true)),
                    onDecline: () => _run(() => widget.membershipService.decideShareRequest(request.id, accept: false)),
                  ),
                ),
              for (final request in pendingShareInvites)
                SmileObjectTile(
                  leading: SmileAvatar(name: request.counterpartLabel, avatarUrl: request.counterpartAvatarUrl, size: 40),
                  title: request.counterpartLabel,
                  subtitleIcon: SmileIcons.pending,
                  subtitle: t.invitedWaiting,
                  subtitleMaxLines: 2,
                  trailing: IconButton(
                    icon: Icon(SmileIcons.close, color: muted),
                    tooltip: t.actionWithdraw,
                    onPressed: () => _run(() => widget.membershipService.withdrawShareRequest(request.id)),
                  ),
                ),
              if (isManager && roster.callerManagesSpace) SmileActionRow(icon: SmileIcons.share, label: t.shareWithSpace, onTap: _inviteShare),
            ],
          ),

        // --- Läuft auf --------------------------------------------------
        // Only Frames of Spaces the caller manages are visible (RLS), so a
        // plain member sees this section only if it has entries.
        if (isManager || _frames.isNotEmpty || _addableFrames.isNotEmpty)
          SmileInfoSection(
            title: t.showsOn,
            children: [
              if (_visibleFrames.isEmpty) SmileSectionHint(icon: SmileIcons.frame, text: t.notOnAnyFrame),
              for (final frame in _visibleFrames)
                SmileObjectTile(
                  leading: objectPicture(
                    key: LocalChanges.framePicture(frame.frameId),
                    name: frameNameOf(frame.frameId, frame.frameName),
                    serverUrl: avatarPathToUrl(frame.avatarPath),
                    size: 40,
                  ),
                  title: frameNameOf(frame.frameId, frame.frameName),
                  subtitle: framePlaysLabel(t, contentMode: frame.contentMode, playingRound: frame.playingRound) != null
                      // A round or not one album (2026-10-14).
                      ? t.frameShowsAlbum(framePlaysLabel(t, contentMode: frame.contentMode, playingRound: frame.playingRound)!)
                      : _frameShows(frame) == widget.channelId
                      ? t.frameShowsThisAlbum
                      // Another album: its name is known only for the server's
                      // own state, not for a switch just made elsewhere.
                      : _frameShows(frame) != frame.currentChannelId || frame.currentAlbumName == null
                          ? null
                          : t.frameShowsAlbum(albumNameOf(frame.currentChannelId!, frame.currentAlbumName!)),
                  subtitleIcon: _showsJustThis(frame) ? SmileIcons.play : null,
                  subtitleHighlight: _showsJustThis(frame),
                  // Same pattern as the albums on the Frame page (2026-10-08).
                  trailing: Icon(SmileIcons.more, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  onTap: () => _showFrameActions(frame),
                ),
              // Putting it onto another Frame: the button at the top.
            ],
          ),

        // --- Leave / delete --------------------------------------------
        if (isMember || isManager || myShares.isNotEmpty)
          SmileInfoSection(
            children: [
              for (final space in myShares)
                SmileActionRow(
                  icon: SmileIcons.delete,
                  label: t.removeFromSpace(space.name),
                  hint: t.removeFromSpaceHint(owner),
                  destructive: true,
                  onTap: () => _removeFromSpace(space, owner, leaveToo: isMember && myShares.length == 1),
                ),
              // Managers too (decision 2026-10-01): they become members of
              // every album automatically (migrations/0052), so they must be
              // able to leave one they don't want to post in.
              if (isMember && myShares.isEmpty)
                SmileActionRow(icon: SmileIcons.leave, label: t.leaveAlbum, destructive: true, onTap: _leave),
              if (isManager)
                SmileActionRow(icon: SmileIcons.delete, label: t.deleteAlbum, destructive: true, onTap: _delete),
            ],
          ),
        const SizedBox(height: 24),
      ],
    );
  }
}
