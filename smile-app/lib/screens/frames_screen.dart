import 'dart:async';

import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import '../services/offline_http_client.dart';

import '../services/avatar_upload.dart';
import '../services/channel_picker_service.dart';
import '../services/frame_service.dart';
import '../services/local_changes.dart';
import '../services/offline.dart';
import '../services/sync_bus.dart';
import '../widgets/empty_album_guard.dart';
import '../widgets/album_covers.dart';
import '../widgets/frame_status.dart';
import '../widgets/friendly_error.dart';
import '../widgets/local_display.dart';
import '../widgets/top_bar_actions.dart';
import 'create_frame_screen.dart';
import 'frame_remote_screen.dart';
import 'frame_settings_screen.dart';

/// The "Frames" tab (decided 2026-10-11): every Frame one manages as a
/// card -- online or not, what it shows, sound and album switching right
/// there. A tap opens its remote control (FrameRemoteScreen).
class FramesScreen extends StatefulWidget {
  const FramesScreen({super.key});

  @override
  State<FramesScreen> createState() => _FramesScreenState();
}

class _FramesScreenState extends State<FramesScreen> with SyncReload {
  final _service = FrameService();
  List<ManagedFrame>? _frames;
  Map<String, ChannelWithActivity> _covers = const {};
  /// Sound flipped on a card, before the server's answer.
  final Map<String, bool> _sound = {};
  /// Switched back on here, before the server's answer.
  final Set<String> _reactivated = {};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.frames);
    });
    unawaited(_loadFromPhoneThenServer());
  }

  @override
  Future<void> onSync() => _load();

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
    try {
      final frames = await _service.listMyFrames(includeRevoked: true);
      if (!mounted) return;
      setState(() {
        _frames = frames;
        _sound.clear();
        _reactivated.removeWhere((id) => frames.any((f) => f.frame.id == id && !f.frame.isRevoked));
        _errorMessage = null;
      });
      // A Frame-Admin's Frames: their albums' covers too (migrations/0089).
      for (final f in frames.where((f) => f.asFrameAdmin)) {
        unawaited(loadFrameAlbumCovers(f.frame.id).then((c) {
          if (mounted) setState(() => _covers = {...c, ..._covers});
        }));
      }
    } catch (e) {
      if (CacheMissException.isIn(e)) return;
      if (!mounted) return;
      final offline = Offline.noteFailure(e);
      final shown = _frames != null;
      setState(() {
        _frames ??= const [];
        // Something already shows: it stays, quietly (2026-11-26).
        if (!shown) _errorMessage = offline ? null : SmileTexts.of(context).frameInfoLoadError(errorReason(context, e));
      });
    }
  }

  bool _isOff(ManagedFrame item) => item.frame.isRevoked && !_reactivated.contains(item.frame.id);

  Future<void> _open(ManagedFrame item) async {
    // Switched off: nothing to control -- its page, with "wieder einschalten".
    if (_isOff(item)) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FrameSettingsScreen(
            frame: item.frame,
            spaceId: item.spaceId,
            spaceName: item.spaceName,
            frameService: _service,
            managesSpace: !item.asFrameAdmin,
          ),
        ),
      );
      if (mounted) await _load();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FrameRemoteScreen(
          frameId: item.frame.id,
          frame: item.frame,
          spaceId: item.spaceId,
          spaceName: item.spaceName,
        ),
      ),
    );
    if (mounted) await _load();
  }

  /// A new Frame: for which Space (if one manages several), then the
  /// setup (another device by QR code, or this device).
  Future<void> _setUpFrame() async {
    final t = SmileTexts.of(context);
    final List<({String id, String name})> spaces;
    try {
      spaces = await _service.listManagedSpaces();
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReasonIn(t, e)));
      return;
    }
    if (!mounted || spaces.isEmpty) return;
    var spaceId = spaces.length == 1 ? spaces.single.id : null;
    spaceId ??= await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t.pickSpaceForFrame),
        children: [
          for (final s in spaces)
            SimpleDialogOption(onPressed: () => Navigator.of(context).pop(s.id), child: Text(spaceNameOf(s.id, s.name))),
        ],
      ),
    );
    if (spaceId == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CreateFrameScreen(spaceId: spaceId!)));
    if (mounted) await _load();
  }

  bool _soundOf(ManagedFrame item) => _sound[item.frame.id] ?? item.frame.videoSound;

  /// "Frame wieder einschalten" right on the card (2026-12-08): on at once.
  Future<void> _reactivate(ManagedFrame item) async {
    setState(() => _reactivated.add(item.frame.id));
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: () => _service.setRevoked(frameId: item.frame.id, revoked: false),
      affects: tablesChanged({'frames'}, spaceIds: {item.spaceId}),
    );
    if (!saved && mounted) setState(() => _reactivated.remove(item.frame.id));
    if (mounted) await _load();
  }

  Future<void> _toggleSound(ManagedFrame item) async {
    final value = !_soundOf(item);
    setState(() => _sound[item.frame.id] = value);
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: () => _service.setVideoSound(frameId: item.frame.id, enabled: value),
      affects: tablesChanged({'frames'}, spaceIds: {item.spaceId}),
    );
    if (!saved && mounted) await _load();
  }

  /// The card's "Album wechseln": its albums as a list, one tap switches.
  Future<void> _switchAlbum(ManagedFrame item) async {
    final t = SmileTexts.of(context);
    final List<FrameChannelAssignment> albums;
    try {
      albums = await _service.listAssignedChannels(item.frame.id);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = t.actionFailed(errorReasonIn(t, e)));
      return;
    }
    if (!mounted) return;
    final current = LocalChanges.instance.text(LocalChanges.frameAlbum(item.frame.id)) ?? item.frame.currentChannelId;
    final picked = await showModalBottomSheet<FrameChannelAssignment>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.s),
              child: Text(t.switchAlbum, style: Theme.of(sheetContext).textTheme.titleMedium),
            ),
            if (albums.isEmpty) SmileSectionHint(icon: SmileIcons.album, text: t.noAlbumAssigned),
            for (final album in albums)
              SmileObjectTile(
                leading: albumCover(album.channelId, album.channelName, _covers, size: 40),
                title: albumNameOf(album.channelId, album.channelName),
                subtitle: album.channelId == current ? t.showingNow : null,
                subtitleIcon: SmileIcons.play,
                subtitleHighlight: true,
                onTap: () => Navigator.of(sheetContext).pop(album),
              ),
            const SizedBox(height: SmileSpacing.m),
          ],
        ),
      ),
    );
    if (picked == null || picked.channelId == current || !mounted) return;
    if (!await confirmAlbumOnFrame(context,
        channelId: picked.channelId, albumName: albumNameOf(picked.channelId, picked.channelName), frameName: item.frame.name)) {
      return;
    }
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbum(item.frame.id): picked.channelId},
      commit: () => _service.showChannelNow(frameId: item.frame.id, channelId: picked.channelId),
      affects: tablesChanged({'frames'}, spaceIds: {item.spaceId}),
    );
    if (saved && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final frames = _frames;
    return Scaffold(
      appBar: AppBar(
        title: SmileFitText(t.frames),
        actions: smileTopBarActions(
          primary: SmileMenuEntry(icon: SmileIcons.add, label: t.connectFrame, onTap: _setUpFrame),
          scanHint: t.scanMenuHintFrames,
          onChanged: _load,
        ),
      ),
      body: frames == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: SmileReadableWidth.padding(context, const EdgeInsets.all(SmileSpacing.m)),
                children: [
                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: SmileSpacing.m),
                      child: Text(_errorMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                  if (frames.isEmpty) SmileEmptyState(icon: SmileIcons.frame, title: t.noFrameYet),
                  // Switched-off Frames last (2026-12-08).
                  for (final item in [...frames.where((f) => !_isOff(f)), ...frames.where(_isOff)]) ...[
                    _FrameCard(
                      item: item,
                      covers: _covers,
                      sound: _soundOf(item),
                      off: _isOff(item),
                      onOpen: () => _open(item),
                      onToggleSound: () => _toggleSound(item),
                      onSwitchAlbum: () => _switchAlbum(item),
                      onReactivate: () => _reactivate(item),
                    ),
                    const SizedBox(height: SmileSpacing.m),
                  ],
                ],
              ),
            ),
    );
  }
}

class _FrameCard extends StatelessWidget {
  const _FrameCard({
    required this.item,
    required this.covers,
    required this.sound,
    required this.onOpen,
    required this.onToggleSound,
    required this.onSwitchAlbum,
    required this.onReactivate,
    this.off = false,
  });

  final ManagedFrame item;
  final Map<String, ChannelWithActivity> covers;
  final bool sound;
  final VoidCallback onOpen;
  final VoidCallback onToggleSound;
  final VoidCallback onSwitchAlbum;
  final VoidCallback onReactivate;
  /// Switched off: dimmed, "Abgeschaltet", only "Frame wieder einschalten".
  final bool off;

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final scheme = Theme.of(context).colorScheme;
    final frame = item.frame;
    final name = frameNameOf(frame.id, frame.name);
    final currentId = LocalChanges.instance.text(LocalChanges.frameAlbum(frame.id)) ?? frame.currentChannelId;
    // The name for an own switch just made comes from the album list.
    final currentName = currentId == null
        ? null
        : currentId == frame.currentChannelId
            ? item.currentAlbumName
            : covers[currentId]?.channelName;

    Widget quick(IconData icon, String label, VoidCallback onTap, {bool on = false}) => Expanded(
          child: Material(
            color: on ? scheme.primaryContainer : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(SmileRadius.m),
            child: InkWell(
              borderRadius: BorderRadius.circular(SmileRadius.m),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 18, color: on ? scheme.primary : scheme.onSurface),
                    const SizedBox(width: 6),
                    Text(label, style: TextStyle(color: on ? scheme.primary : scheme.onSurface)),
                  ],
                ),
              ),
            ),
          ),
        );

    final header = Row(
                children: [
                  SmileStatusDot(
                    online: !off && frame.isOnline,
                    child: objectPicture(
                      key: LocalChanges.framePicture(frame.id),
                      name: name,
                      serverUrl: avatarPathToUrl(frame.avatarPath),
                      size: 48,
                    ),
                  ),
                  const SizedBox(width: SmileSpacing.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: Theme.of(context).textTheme.titleMedium),
                        Text(
                          off
                              ? [t.frameRevoked, if (item.spaceName.isNotEmpty) item.spaceName].join(' · ')
                              : frameStatusLine(t, frame, spaceName: item.spaceName),
                          style: TextStyle(fontSize: 12.5, color: off ? scheme.primary : scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  // Only Frame-Admin of it (migrations/0089).
                  if (item.asFrameAdmin) ...[
                    const SmileRoleBadge(role: SmileRole.frameAdmin),
                    const SizedBox(width: SmileSpacing.s),
                  ],
                  Icon(SmileIcons.chevron, color: scheme.onSurfaceVariant),
                ],
              );

    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(SmileRadius.l),
      child: InkWell(
        borderRadius: BorderRadius.circular(SmileRadius.l),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(SmileSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (off) Opacity(opacity: 0.55, child: header) else header,
              if (off && !item.asFrameAdmin) ...[
                const SizedBox(height: SmileSpacing.m),
                Row(children: [quick(SmileIcons.restore, t.reactivateFrame, onReactivate, on: true)]),
              ],
              if (!off && currentId != null) ...[
                const SizedBox(height: SmileSpacing.m),
                Row(
                  children: [
                    albumCover(currentId, currentName ?? '', covers, size: 40),
                    const SizedBox(width: SmileSpacing.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.nowShowingLabel, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                          Text(
                            framePlaysLabel(t, contentMode: frame.contentMode, playingRound: frame.playingRound) ??
                                (currentName == null ? '…' : albumNameOf(currentId, currentName)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              if (!off) const SizedBox(height: SmileSpacing.m),
              if (!off) Row(
                children: [
                  // A switch showing the state, the same words everywhere
                  // (2026-12-12: "Ton aus" was the state here, the action
                  // on the Frame).
                  Expanded(
                    child: Material(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(SmileRadius.m),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(SmileRadius.m),
                        onTap: onToggleSound,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(SmileSpacing.m, 2, SmileSpacing.xs, 2),
                          child: Row(
                            children: [
                              Icon(sound ? SmileIcons.soundOn : SmileIcons.soundOff, size: 18),
                              const SizedBox(width: 6),
                              // Two lines when narrow (2026-12-30: "Ton b…" was cut off).
                              Expanded(child: Text(t.tileVideoSound, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(height: 1.2))),
                              Transform.scale(
                                scale: 0.8,
                                child: Switch(
                                  value: sound,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  onChanged: (_) => onToggleSound(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: SmileSpacing.s),
                  quick(SmileIcons.switchAlbum, t.switchAlbum, onSwitchAlbum),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
