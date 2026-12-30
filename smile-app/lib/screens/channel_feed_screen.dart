import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import '../services/media_image_cache.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/perf.dart';
import '../services/screen_report.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../main.dart';
import '../services/album_sounds.dart';
import '../services/media_cache_service.dart';
import '../services/media_export.dart';
import '../services/video_limit.dart';
import '../services/media_service.dart';
import '../services/membership_service.dart';
import '../services/offline_http_client.dart';
import '../services/sync_bus.dart';
import 'package:smile_design_system/smile_design_system.dart';
import '../services/channel_service.dart';
import '../services/avatar_upload.dart';
import '../services/frame_service.dart';
import '../services/foreground_notifications.dart';
import '../services/object_picture_service.dart';
import 'album_info_screen.dart';
import 'capture_preview_screen.dart';
import 'send_preview_screen.dart';
import '../services/preferred_frame.dart';
import '../widgets/empty_album_guard.dart';
import '../widgets/friendly_error.dart';
import '../widgets/capture_choice.dart';
import '../widgets/album_covers.dart';
import '../widgets/local_display.dart';
import '../services/offline.dart';
import '../services/upload_queue.dart';
import '../services/local_changes.dart';
import '../services/channel_picker_service.dart';
import 'media_pager_screen.dart';
import 'photo_viewer_screen.dart';
import 'frame_remote_screen.dart';
import '../services/tips.dart';
import '../services/tip_cards.dart';
import '../services/test_media.dart';
import 'album_slideshow_screen.dart';
import 'video_player_screen.dart';

/// WhatsApp-style chat feed: sorted chronologically top(oldest) to
/// bottom(newest), other members' photos on the left with their avatar
/// and name above the image, the caller's own on the right with neither
/// (same convention WhatsApp uses for its own outgoing messages).
class ChannelFeedScreen extends StatefulWidget implements FeedbackScreenLabel {
  ChannelFeedScreen({
    super.key,
    required this.channelId,
    required this.channelName,
    MediaService? mediaService,
    MembershipService? membershipService,
  })  : mediaService = mediaService ?? MediaService(),
        membershipService = membershipService ?? MembershipService();

  final String channelId;
  final String channelName;

  /// "Screenshot melden": where it happened (Verwaltung only).
  @override
  String get feedbackLabel => 'Album „$channelName“';
  final MediaService mediaService;
  final MembershipService membershipService;

  @override
  State<ChannelFeedScreen> createState() => _ChannelFeedScreenState();
}

class _ChannelFeedScreenState extends State<ChannelFeedScreen> with SyncReload {
  // Tips point at these (2026-10-18).
  final _slideshowKey = GlobalKey();
  bool _tipOffered = false;

  /// One tip for this page, once its photos are there: the Frame symbol,
  /// else the slideshow, else selecting several.
  void _offerTip() {
    if (_tipOffered || !mounted) return;
    _tipOffered = true;
    final hasReady = (_items ?? const <MediaItem>[]).any((i) => i.isReady);
    Tips.offerFirst(context, [
      if (hasReady) (TipId.slideshow, _slideshowKey),
      if (hasReady) (TipId.selectPhotos, null),
    ]);
  }

  List<MediaItem>? _items;

  /// What the server had at the last load: others' new photos since then
  /// make the "receive" plop (AlbumSounds), not the album's first load.
  Set<String>? _seenIds;
  late String _channelName = widget.channelName;
  /// This phone's own photos/videos on their way (UploadQueue), newest
  /// first -- shown at once, the server's copy takes over once it's there.
  List<QueuedUpload> get _pendingUploads => UploadQueue.instance.itemsFor(widget.channelId);
  StreamSubscription<QueuedUpload>? _queueFailures;
  /// Each one ticks once, the moment it appears in the album.
  final Set<String> _ticked = {};
  String? _errorMessage;
  String? _statusMessage;
  final Set<String> _selectedIds = {};
  /// For the album's own cover next to its name in the top bar, as
  /// WhatsApp shows the group picture (2026-10-09).
  Map<String, ChannelWithActivity> _covers = const {};
  /// The Frames this album is on (only those the caller manages, RLS) --
  /// the Frame symbol in the top bar opens their remote (2026-10-11).
  List<FrameShowing> _frames = const [];
  // WhatsApp's own "floating" date header: pinned at the top of the
  // visible feed, updating to whichever day's messages are currently
  // scrolled to the top. Not a real sliver-pinned header (that needs
  // `CustomScrollView` + `SliverPersistentHeader`, whose pinning behavior
  // combined with `reverse: true` was judged too easy to get subtly
  // backwards to risk here) -- instead a plain overlay `Positioned` on
  // top of the list, whose text is recomputed by measuring each date
  // separator's actual on-screen position after every scroll frame.
  final _feedStackKey = GlobalKey();
  final Map<String, GlobalKey> _dateSeparatorKeys = {};
  final _scrollController = ScrollController();
  DateTime? _stickyDate;
  // "Ausblenden" (any member, personal, reversible, Smile-App only) is a
  // completely separate feature from "Löschen" (sender/admin only,
  // permanent, everywhere) -- this just switches which feed is being
  // browsed, it never interacts with multi-select/delete state.
  bool _showingHidden = false;
  bool get _selectionMode => _selectedIds.isNotEmpty;

  // A viewer who can see this channel only via a Space they own being
  // shared into it (channel_shares) never posted here -- null while
  // loading, so the FAB stays hidden rather than briefly flashing the
  // wrong affordance.
  MyChannelMembershipStatus? _myStatus;
  bool _isRequestingMembership = false;

  @override
  void initState() {
    super.initState();
    // "Wusstest du?" (2026-10-29).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tips.offerCard(context, TipPage.album);
    });
    // Photos arriving in this album need no notification while it is open.
    ForegroundNotifications.openAlbumId = widget.channelId;
    _loadFromCacheThenRefresh();
    _loadCover();
    _loadFrames();
    unawaited(_loadMyStatus());
    _scrollController.addListener(_updateStickyDate);
    _scrollController.addListener(_onScrolling);
    // Already there (e.g. waiting from before): no tick for those.
    _ticked.addAll(_pendingUploads.map((p) => p.id));
    UploadQueue.instance.addListener(_onQueue);
    _queueFailures = UploadQueue.instance.failures.listen((item) {
      if (mounted && item.channelId == widget.channelId) {
        final t = SmileTexts.of(context);
        setState(() => _errorMessage = item.failReason == 'space_full' ? t.sendFailedSpaceFull : t.sendFailed);
      }
    });
  }

  void _onQueue() {
    if (!mounted) return;
    setState(() {});
    for (final item in _pendingUploads) {
      // The tick comes the moment it appears in the album (decided
      // 2026-10-12), one per photo/video -- not when its ring goes.
      if (_ticked.add(item.id)) _tickNow();
    }
    if (_pendingUploads.any((p) => p.done)) unawaited(_handOver());
  }

  // Other members' uploads/processing completions/deletes, a hide on this
  // user's other device, a membership decision, a name change -- all
  // arrive as FCM sync pushes (SyncBus). The feed is the one expensive
  // reload, so it only reacts to changes concerning this channel (or a
  // profile, which may be a sender's name/avatar shown here).
  @override
  bool isSyncRelevant(SyncEvent event) {
    // Our own "seen" marker moving (album_reads, see markAlbumSeen) changes
    // nothing on this screen -- only the album list's counter.
    if (event.tables.length == 1 && event.tables.contains('album_reads')) return false;
    return event.channelIds.contains(widget.channelId) ||
        event.tables.contains('profiles') ||
        event.tables.contains('media_item_hides');
  }

  @override
  Future<void> onSync() async {
    if (await closeIfGone(context, table: 'channels', id: widget.channelId)) return;
    await _refreshAll();
    _loadCover();
    _loadFrames();
  }

  /// The caller's Frames that may show this album (one tap on the Frame
  /// symbol puts it on the preferred one, 2026-10-18).
  List<({String frameId, String frameName, String? avatarPath, String spaceName})> _albumFrames = const [];

  void _loadFrames() {
    unawaited(FrameService().listFramesForAlbum(widget.channelId).then((frames) {
      if (mounted) setState(() => _albumFrames = frames);
    }).catchError((Object _) {}));
    unawaited(ChannelService().listFramesShowing(widget.channelId).then((frames) async {
      if (mounted) setState(() => _frames = frames);
      final favorites = await FrameService().favoritesOf(frames.map((f) => f.frameId).toList());
      if (mounted) setState(() => _favoriteFrames = favorites);
    }).catchError((Object _) {}));
  }

  /// Which photos are Lieblingsbilder of which of this album's Frames --
  /// the heart in the photo/video viewer shows it (2026-10-14).
  Map<String, Set<String>> _favoriteFrames = const {};

  /// A photo/video still on its way: full screen straight from the phone.
  Future<void> _openQueued(QueuedUpload item) async {
    final Widget screen;
    if (item.isVideo) {
      final path = item.localVideoPath;
      if (path == null) return;
      screen = VideoPlayerScreen(mediaId: item.mediaItemId ?? item.id, url: null, localPath: path, caption: item.caption);
    } else {
      final bytes = item.tileBytes;
      if (bytes == null) return;
      screen = PhotoViewerScreen.local(localBytes: bytes, localCaption: item.caption);
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  /// Newest first, only what is ready (and not just removed here).
  Future<void> _playSlideshow() async {
    unawaited(Tips.markUsed(TipId.slideshow));
    final items = (_items ?? const <MediaItem>[]).where((i) => i.isReady && !_isGoneHere(i.id)).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (items.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => AlbumSlideshowScreen(albumName: _shownName, items: items)),
    );
  }

  /// "Jetzt am Frame zeigen" (2026-10-14): the Frame shows this photo at
  /// once (on several Frames, which one first). A short note says so -- or
  /// that the Frame is offline and nothing will change there (2026-10-28,
  /// Ernst: a tap gave no answer at all).
  Future<void> _showOnFrame(String mediaItemId) async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final frame = await _pickFrame();
    if (frame == null) return;
    unawaited(HapticFeedback.selectionClick());
    final service = FrameService();
    final online = service.getFrame(frame.frameId).then((f) => f.isOnline, onError: (_) => true);
    var sent = true;
    try {
      await service.sendCommand(frameId: frame.frameId, command: 'show', mediaItemId: mediaItemId);
    } catch (_) {
      sent = false;
    }
    final reached = sent && await online;
    final name = frameNameOf(frame.frameId, frame.frameName);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: SmileNamedText(reached ? t.showOnFrameSent(name) : t.showOnFrameOffline(name), names: [name]),
      ));
  }

  /// "Lieblingsbild für den Frame" (2026-10-14): onto the Frame's
  /// Lieblingsbilder (on several Frames, which one first).
  /// The heart marks or takes back -- on the picked Frame. Returns whether
  /// the photo is a Lieblingsbild of any Frame afterwards (the heart's fill).
  Future<bool?> _toggleFavorite(String mediaItemId) async {
    // Several Frames: one heart per Frame (2026-10-15).
    if (_frames.length > 1) {
      await _favoriteSheet(mediaItemId);
      return _favoriteFrames[mediaItemId]?.isNotEmpty ?? false;
    }
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final frame = await _pickFrame();
    if (frame == null) return null;
    final on = !(_favoriteFrames[mediaItemId]?.contains(frame.frameId) ?? false);
    unawaited(HapticFeedback.selectionClick());
    final before = _favoriteFrames;
    setState(() {
      final frames = {...?_favoriteFrames[mediaItemId]};
      on ? frames.add(frame.frameId) : frames.remove(frame.frameId);
      _favoriteFrames = {..._favoriteFrames, mediaItemId: frames};
    });
    final saved = await LocalChanges.instance.run(
      overrides: const {},
      commit: () => on
          ? FrameService().addFavorite(frameId: frame.frameId, mediaItemId: mediaItemId)
          : FrameService().removeFavorites(frameId: frame.frameId, mediaItemIds: [mediaItemId]),
      affects: tablesChanged({'frame_favorites'}),
    );
    if (!saved) {
      if (mounted) setState(() => _favoriteFrames = before);
      return before[mediaItemId]?.isNotEmpty ?? false;
    }
    final name = frameNameOf(frame.frameId, frame.frameName);
    messenger.showSnackBar(SnackBar(content: SmileNamedText(on ? t.favoriteAddedTo(name) : t.favoriteRemovedFrom(name), names: [name])));
    return _favoriteFrames[mediaItemId]?.isNotEmpty ?? false;
  }

  /// "Lieblingsbild für …": every Frame of this album with its own heart --
  /// where the photo is marked shows at once, each one switches on its own.
  Future<void> _favoriteSheet(String mediaItemId) async {
    final t = SmileTexts.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          Future<void> toggle(FrameShowing frame) async {
            final on = !(_favoriteFrames[mediaItemId]?.contains(frame.frameId) ?? false);
            unawaited(HapticFeedback.selectionClick());
            void apply(bool value) {
              final frames = {...?_favoriteFrames[mediaItemId]};
              value ? frames.add(frame.frameId) : frames.remove(frame.frameId);
              _favoriteFrames = {..._favoriteFrames, mediaItemId: frames};
              if (mounted) setState(() {});
              setSheet(() {});
            }

            apply(on);
            final saved = await LocalChanges.instance.run(
              overrides: const {},
              commit: () => on
                  ? FrameService().addFavorite(frameId: frame.frameId, mediaItemId: mediaItemId)
                  : FrameService().removeFavorites(frameId: frame.frameId, mediaItemIds: [mediaItemId]),
              affects: tablesChanged({'frame_favorites'}),
            );
            if (!saved) apply(!on);
          }

          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.s),
                  child: Text(t.favoriteForWhich, style: Theme.of(context).textTheme.titleMedium),
                ),
                for (final frame in _frames)
                  Builder(builder: (context) {
                    final marked = _favoriteFrames[mediaItemId]?.contains(frame.frameId) ?? false;
                    return ListTile(
                      leading: objectPicture(
                        key: LocalChanges.framePicture(frame.frameId),
                        name: frameNameOf(frame.frameId, frame.frameName),
                        serverUrl: avatarPathToUrl(frame.avatarPath),
                        size: 40,
                      ),
                      title: Text(frameNameOf(frame.frameId, frame.frameName)),
                      subtitle: Text(marked ? t.favoriteStateOn : t.favoriteStateOff),
                      trailing: Icon(
                        marked ? SmileIcons.heartFilled : SmileIcons.heart,
                        color: marked ? SmileTheme.primary : null,
                        size: 28,
                      ),
                      onTap: () => toggle(frame),
                    );
                  }),
                const SizedBox(height: SmileSpacing.s),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<FrameShowing?> _pickFrame() async {
    final t = SmileTexts.of(context);
    if (_frames.length == 1) return _frames.single;
    return showDialog<FrameShowing>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t.pickFrame),
        children: [
          for (final f in _frames)
            SimpleDialogOption(onPressed: () => Navigator.of(context).pop(f), child: Text(frameNameOf(f.frameId, f.frameName))),
        ],
      ),
    );
  }

  /// The album's info page -- from its name in the bar or from ⋮.
  Future<void> _openInfo() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AlbumInfoScreen(
          channelId: widget.channelId,
          channelName: _channelName,
          onRenamed: (name) => setState(() => _channelName = name),
        ),
      ),
    );
    // The cover may have been changed there.
    _loadCover();
  }

  PopupMenuItem<VoidCallback> _menuItem(IconData icon, String label, VoidCallback onTap) => PopupMenuItem(
        value: onTap,
        child: Row(children: [Icon(icon, size: 20), const SizedBox(width: SmileSpacing.m), Text(label)]),
      );

  /// A section heading in the ⋮ menu (2026-12-10: Album / Frame / Fotos).
  List<PopupMenuEntry<VoidCallback>> _menuSection(String label, {bool first = false}) => [
        if (!first) const PopupMenuDivider(height: 9),
        PopupMenuItem<VoidCallback>(
          enabled: false,
          height: 28,
          child: Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ];

  Future<void> _invitePerson() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AlbumInfoScreen(
          channelId: widget.channelId,
          channelName: _channelName,
          startInvite: true,
          onRenamed: (name) => setState(() => _channelName = name),
        ),
      ),
    );
    _loadCover();
  }

  /// One tap on the Frame symbol (2026-10-18): this album on the preferred
  /// Frame right away -- put on it first if needed --, with "Rückgängig".
  Future<void> _showOnPreferredFrame() async {
    unawaited(Tips.markUsed(TipId.frameButton));
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final frames = _albumFrames;
    if (frames.isEmpty) {
      if (_frames.isNotEmpty) await _openFrame();
      return;
    }
    final preferredId = await PreferredFrame.get();
    var frame = frames.where((f) => f.frameId == preferredId).firstOrNull ?? (frames.length == 1 ? frames.single : null);
    if (frame == null) {
      if (!mounted) return;
      final picked = await showModalBottomSheet<({String frameId, bool remember})>(
        context: context,
        showDragHandle: true,
        builder: (_) => _FramePickSheet(frames: frames),
      );
      if (picked == null) return;
      frame = frames.firstWhere((f) => f.frameId == picked.frameId);
      if (picked.remember) await PreferredFrame.set(picked.frameId);
    }
    final target = frame;
    if (!mounted) return;
    if (!await confirmAlbumOnFrame(context,
        channelId: widget.channelId, albumName: _shownName, frameName: frameNameOf(target.frameId, target.frameName))) {
      return;
    }
    String? previous;
    try {
      previous = (await FrameService().getFrame(target.frameId)).currentChannelId;
    } catch (_) {}
    final onIt = _frames.any((f) => f.frameId == target.frameId);
    final saved = await LocalChanges.instance.run(
      overrides: {LocalChanges.frameAlbum(target.frameId): widget.channelId},
      commit: () async {
        if (!onIt) await FrameService().assignChannel(frameId: target.frameId, channelId: widget.channelId);
        await FrameService().showChannelNow(frameId: target.frameId, channelId: widget.channelId);
      },
      affects: tablesChanged({'frames', 'frame_channels'}, channelIds: {widget.channelId}),
    );
    if (!saved || !mounted) return;
    _loadFrames();
    final name = frameNameOf(target.frameId, target.frameName);
    final before = previous;
    messenger.showSnackBar(SnackBar(
      // With an action Flutter keeps a snack bar until it is swiped away
      // (2026-10-18: it stayed for good) -- this one goes after a few seconds.
      persist: false,
      duration: const Duration(seconds: 6),
      content: SmileNamedText(t.frameSwitched(name, _shownName), names: [name, _shownName]),
      action: before == null || before == widget.channelId
          ? null
          : SnackBarAction(
              label: t.undo,
              onPressed: () => unawaited(LocalChanges.instance.run(
                overrides: {LocalChanges.frameAlbum(target.frameId): before},
                commit: () => FrameService().showChannelNow(frameId: target.frameId, channelId: before),
                affects: tablesChanged({'frames'}),
              )),
            ),
    ));
  }

  Future<void> _openFrame() async {
    unawaited(Tips.markUsed(TipId.frameButton));
    final t = SmileTexts.of(context);
    var frame = _frames.length == 1 ? _frames.single : null;
    frame ??= await showDialog<FrameShowing>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(t.pickFrame),
        children: [
          for (final f in _frames)
            SimpleDialogOption(onPressed: () => Navigator.of(context).pop(f), child: Text(frameNameOf(f.frameId, f.frameName))),
        ],
      ),
    );
    if (frame == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FrameRemoteScreen(frameId: frame!.frameId)));
    _loadFrames();
  }

  Widget _headerLine(SmileTexts t) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final cover = _covers[widget.channelId]?.spaces.firstOrNull;
    final spaceName = cover != null ? spaceNameOf(cover.id, cover.name) : _spaceName;
    final count = _memberCount;
    final style = TextStyle(fontSize: 12, color: muted);
    if (spaceName == null || count == null) {
      // Not known yet: an empty line of the same height, nothing that flashes.
      return Text(' ', maxLines: 1, style: style);
    }
    return Row(
      children: [
        Icon(
          _ownSpace ? SmileIcons.spaceFilled : SmileIcons.space,
          size: 13,
          color: _ownSpace ? Theme.of(context).colorScheme.primary : muted,
        ),
        const SizedBox(width: 4),
        // Only the Space name gives way (2026-12-14): the count is
        // a person icon + number that always keeps its room.
        Flexible(
          child: Text(spaceName, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
        Text(' · ', style: style),
        Semantics(
          label: t.personCount(count),
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(SmileIcons.person, size: 13, color: muted),
              const SizedBox(width: 2),
              Text('$count', style: style),
            ],
          ),
        ),
      ],
    );
  }

  void _loadCover() {
    unawaited(loadAlbumCovers().then((covers) {
      if (mounted) setState(() => _covers = covers);
    }));
    unawaited(_loadHeader());
  }

  /// Under the album's name (2026-12-10): "Bergoma · 3 Personen" instead of
  /// "Tippen für Infos und Personen", which never fitted. Own Space: coral icon.
  int? _memberCount;
  bool _ownSpace = false;

  /// May invite people into this album (its Admin / creator).
  bool _canInvite = false;
  String? _spaceName;
  /// The last header line per album, so reopening one shows it at once
  /// (2026-12-11: "Tippen für Infos…" flashed up before "Bergoma · 4 Personen").
  static final Map<String, ({int count, bool own, bool invite, String? space})> _headerCache = {};

  void _applyHeader(({int count, bool own, bool invite, String? space}) h) {
    if (!mounted) return;
    setState(() {
      _memberCount = h.count;
      _ownSpace = h.own;
      _canInvite = h.invite;
      _spaceName = h.space;
    });
  }

  Future<void> _loadHeader() async {
    final cached = _headerCache[widget.channelId];
    if (cached != null) _applyHeader(cached);
    Future<void> load() async {
      // The same list as the album's info page (all members, even in another
      // Space, where the caller's own table access sees only part of them).
      final roster = await widget.membershipService.listChannelMembers(widget.channelId);
      final h = (count: roster.members.length, own: roster.callerManagesSpace, invite: roster.callerIsSco, space: roster.homeSpaceName);
      _headerCache[widget.channelId] = h;
      _applyHeader(h);
    }
    // What the phone kept from last time first, then the server.
    if (cached == null) {
      try {
        await OfflineCachingClient.fromPhone(load);
      } catch (_) {}
    }
    try {
      await load();
    } catch (_) {
      // Then the line keeps what it has.
    }
  }



  /// Pull-to-refresh's own handler: also re-checks membership status, not
  /// just the feed itself -- nothing else notices when the channel's SCO
  /// decides a pending request/invite on their own device (same gap
  /// album_info_screen.dart and news_screen.dart have), so
  /// without this the FAB stays stuck on "Anfrage gesendet" forever even
  /// after being approved.
  Future<void> _refreshAll() => Future.wait([_load(), _loadMyStatus()]);

  Future<void> _loadMyStatus() async {
    try {
      final status = await widget.membershipService.getMyMembershipStatus(widget.channelId);
      if (!mounted) return;
      setState(() => _myStatus = status);
    } catch (_) {
      // Best-effort -- worst case the upload FAB stays hidden for a
      // member whose status failed to load, never the reverse.
    }
  }

  Future<void> _requestMembership() async {
    setState(() => _isRequestingMembership = true);
    try {
      await widget.membershipService.requestMembership(widget.channelId);
      await _loadMyStatus();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(SmileTexts.of(context).membershipRequestFailed(errorReason(context, e)))));
    } finally {
      if (mounted) setState(() => _isRequestingMembership = false);
    }
  }

  Future<void> _withdrawMembershipRequest() async {
    final requestId = _myStatus?.pendingRequestId;
    if (requestId == null) return;
    setState(() => _isRequestingMembership = true);
    try {
      await widget.membershipService.withdrawMembershipRequest(requestId);
      await _loadMyStatus();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(SmileTexts.of(context).withdrawFailed(errorReason(context, e)))));
    } finally {
      if (mounted) setState(() => _isRequestingMembership = false);
    }
  }

  /// Finds whichever date separator has most recently scrolled to (or
  /// past) the top of the feed and shows its date in the floating
  /// overlay -- re-measured after every scroll frame via the real
  /// `RenderBox` positions, not anything derived from scroll offset
  /// math, so it stays correct regardless of each bubble's (now
  /// variable, aspect-ratio-dependent) height.
  ///
  /// Deliberately shows *nothing* until a separator has actually reached
  /// the top edge (`dy <= 4`): an earlier version fell back to whichever
  /// separator was merely nearest the top while still fully visible
  /// further down the screen -- which, since the floating copy is always
  /// anchored right at the top, just put two identical date pills on
  /// screen at once with a gap between them. As long as a section's own
  /// inline separator is still visibly on screen, it already tells the
  /// user the date; the floating copy only earns its place once that
  /// inline separator has scrolled away and needs a stand-in.
  ///
  /// A short day (little or no content between two date changes) can
  /// still collide the floating copy with a *different*, later separator
  /// that's already close to the top too -- e.g. a day with only one
  /// short photo scrolls its own separator past (earning the float) just
  /// as the next day's separator arrives right underneath it. Suppress
  /// the float whenever any separator sits within its own rendered
  /// footprint of the top, whether or not that's the one being replaced.
  static const _stickyOverlayFootprintPx = 40.0;

  /// Like WhatsApp, the floating date only shows while scrolling and a
  /// moment after; at rest it never covers a photo or its title
  /// (2026-10-21, test suite find 23).
  bool _scrolling = false;
  Timer? _scrollingTimer;
  void _onScrolling() {
    if (!_scrolling) setState(() => _scrolling = true);
    _scrollingTimer?.cancel();
    _scrollingTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _scrolling = false);
    });
  }

  void _updateStickyDate() {
    final stackBox = _feedStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || !stackBox.attached) return;
    final stackTop = stackBox.localToGlobal(Offset.zero).dy;

    DateTime? passedCandidate;
    double passedBestDy = double.negativeInfinity;
    var anotherSeparatorCrowdsTheTop = false;

    for (final entry in _dateSeparatorKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy - stackTop;
      // Its pill is still visible until the whole box has passed the top
      // (2026-10-11: counting only its top edge put both on screen).
      final bottom = dy + box.size.height;
      final date = DateTime.parse(entry.key);
      // Already scrolled to/past the top -- among those, the one closest
      // to it (largest dy that's still <= the small threshold) is the
      // section currently pinned.
      if (bottom <= 4 && dy > passedBestDy) {
        passedBestDy = dy;
        passedCandidate = date;
      }
      // A separator that hasn't fully passed yet but is already within
      // the floating pill's own footprint would sit right where the
      // float renders -- showing both would visually collide.
      if (bottom > 4 && dy <= _stickyOverlayFootprintPx) anotherSeparatorCrowdsTheTop = true;
    }

    final next = anotherSeparatorCrowdsTheTop ? null : passedCandidate;
    if (next != _stickyDate) setState(() => _stickyDate = next);
  }

  /// Kept so a note about this album can go when the album is left
  /// (2026-10-18: "Küche zeigt jetzt Boot" showed on in another album).
  ScaffoldMessengerState? _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    _messenger?.hideCurrentSnackBar();
    // Only clear it if no other feed took over in the meantime.
    if (ForegroundNotifications.openAlbumId == widget.channelId) ForegroundNotifications.openAlbumId = null;
    _scrollingTimer?.cancel();
    _scrollController.dispose();
    UploadQueue.instance.removeListener(_onQueue);
    unawaited(_queueFailures?.cancel());
    super.dispose();
  }

  /// Pictures that failed to load (2026-12-30, Ernst: an album not opened for
  /// a long time showed empty bubbles until scrolling). The cached feed
  /// carries signed URLs that expire after an hour; a picture not on the
  /// phone any more fails with the old URL. The image is keyed on the media
  /// id, so the fresh URL from _load() alone would not make the tile try
  /// again -- once failed, the tile is keyed on its URL, so a new URL builds
  /// it anew and it loads.
  final Set<String> _failedImages = {};
  Key? _retryKey(String cacheKey, String url) => _failedImages.contains(cacheKey) ? ValueKey(url) : null;

  /// Paints the last-known feed instantly from local cache (if any) so the
  /// screen isn't a blank spinner on every open, then kicks off the real
  /// network fetch in the background. Signed URLs are short-lived, so the
  /// cached paint is only ever a brief placeholder until `_load()` replaces
  /// it with fresh data.
  Future<void> _loadFromCacheThenRefresh() async {
    Perf.start('feed cache');
    Perf.start('feed network');
    final cached = await MediaCacheService.load(widget.channelId);
    if (cached != null && mounted && _items == null) {
      setState(() => _items = cached);
    }
    Perf.end('feed cache', '${cached?.length ?? 0} items');
    await _load();
  }

  Future<void> _load() async {
    final List<MediaItem> items;
    // Own photos already in the album on the server before this load
    // started (a photo is ready the moment it is in).
    final sentBefore = {
      for (final p in _pendingUploads)
        if (p.done && !p.isVideo && p.mediaItemId != null) p.mediaItemId!,
    };
    try {
      items = _showingHidden
          ? await widget.mediaService.fetchHiddenMedia(widget.channelId)
          : await widget.mediaService.fetchReadyMedia(widget.channelId);
      // Opening the album (and staying in it while new posts arrive)
      // counts as seen -- clears the unread counter. Best-effort.
      if (!_showingHidden) unawaited(ChannelService().markAlbumSeen(widget.channelId).catchError((_) {}));
    } catch (e) {
      if (!mounted) return;
      // Without this, a permission/network failure here left _items stuck
      // at null forever -- an unexplained, permanent loading spinner, since
      // nothing else ever calls setState to move past it.
      // Offline: the photos last loaded stay, the hint above says why
      // nothing new comes (2026-10-09).
      // Never an error on screen (2026-10-11): what was loaded last stays.
      Offline.noteFailure(e);
      debugPrint('SmileFeed: load failed: $e');
      setState(() => _items ??= const []);
      return;
    }
    Offline.reachedServer();
    Perf.end('feed network', '${items.length} items');
    if (!mounted) return;

    if (!_showingHidden) {
      // Fully download and decode each now-ready item that's still covered
      // by a local pending tile *before* swapping -- otherwise
      // CachedNetworkImage briefly paints its placeholder (or the blurry
      // preview) for the one frame it takes to fetch the real thumbnail,
      // which is exactly the "blur then sharp" pop this is trying to
      // avoid. Once precached, the widget paints straight from Flutter's
      // image cache with no placeholder frame at all. Irrelevant in the
      // hidden view, which never has pending uploads of its own.
      //
      // Iterate a snapshot, not the live list: `_load()` can run
      // concurrently with itself (the SyncBus-triggered debounced
      // call can fire while `_pickAndUpload`'s own retry-loop call is still
      // awaiting a precacheImage below), and the *other* call's `setState`
      // mutating `_pendingUploads` mid-iteration throws
      // ConcurrentModificationError.
      for (final pending in _pendingUploads.toList()) {
        MediaItem? readyItem;
        for (final item in items) {
          if (item.id == pending.mediaItemId && item.isReady) {
            readyItem = item;
            break;
          }
        }
        final url = readyItem == null
            ? null
            : readyItem.isVideo
                ? readyItem.thumbnailUrl // a video's display URL is the MP4 itself
                : readyItem.thumbnailUrl ?? readyItem.displayUrl;
        if (url == null) continue;
        if (!mounted) return;
        await precacheImage(CachedNetworkImageProvider(url, cacheKey: '${readyItem!.id}_grid', cacheManager: mediaImageCache), context);
      }
      if (!mounted) return;
    }

    setState(() => _items = items);
    if (!_showingHidden) {
      final me = supabase.auth.currentUser?.id;
      final seen = _seenIds;
      if (seen != null && items.any((i) => i.isReady && i.senderId != me && !seen.contains(i.id))) AlbumSounds.received();
      _seenIds = {for (final i in items) i.id};
    }
    if (items.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _offerTip());
    if (!_showingHidden) {
      // Keep showing the full-quality local bytes (no spinner, no interim
      // blurry preview) for as long as *this device's own* upload isn't
      // actually ready yet -- only swap to the real thumbnail once it
      // truly is, so there's exactly one clean handoff instead of
      // local-preview -> blurry-server-preview -> real-thumbnail.
      for (final p in _pendingUploads) {
        if (p.done && p.mediaItemId != null && items.any((i) => i.id == p.mediaItemId && i.isReady)) {
          UploadQueue.instance.forget(p);
        } else if (sentBefore.contains(p.mediaItemId) && !items.any((i) => i.id == p.mediaItemId)) {
          // Sent, but no longer on the server: someone deleted it meanwhile
          // (Fund 44, 2026-10-26) -- the local copy must not stay behind.
          UploadQueue.instance.forget(p);
        }
      }
    }
    if (!_showingHidden) unawaited(MediaCacheService.save(widget.channelId, items));
    // The date separators this data produces don't have a RenderBox yet
    // until after this frame lays them out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateStickyDate();
    });
  }

  void _toggleHiddenView() {
    setState(() {
      _showingHidden = !_showingHidden;
      _items = null; // brief spinner while switching feeds, same as first open
      _selectedIds.clear();
    });
    unawaited(_load());
  }


  Future<void> _pickAndUpload() async {
    // Photos and videos, several at once, one picker (decisions 2026-10-01:
    // videos of any length; 2026-10-08: multiple selection, mixed).
    final picked = smileTestMode ? await pickTestMedia() : await ImagePicker().pickMultipleMedia(imageQuality: 90);
    if (picked.isEmpty || !mounted) return;
    // A preview with an optional title per item first (2026-10-17).
    final captions = await Navigator.of(context).push<List<String?>>(
      MaterialPageRoute(builder: (_) => SendPreviewScreen(files: picked, albumName: _channelName)),
    );
    if (captions == null || !mounted) return;
    await _uploadFiles(picked, captions: captions);
  }

  /// The album's own camera (decided 2026-10-08): photo or video, then a
  /// preview offers "Senden" or "Nochmal" before anything is uploaded.
  Future<void> _chooseCapture() async {
    var captured = await captureWithChoice(context);
    final caption = TextEditingController();
    while (captured != null) {
      if (!mounted) return;
      final (:file, :isVideo) = captured;
      final decision = await Navigator.of(context).push<CaptureDecision>(
        MaterialPageRoute(
          builder: (_) =>
              CapturePreviewScreen(file: File(file.path), isVideo: isVideo, albumName: _channelName, caption: caption),
        ),
      );
      if (!mounted) return;
      if (decision == CaptureDecision.send) {
        await _uploadFiles([file], captions: [caption.text]);
        return;
      }
      if (decision != CaptureDecision.retake) return;
      final again = await capture(video: isVideo);
      captured = again == null ? null : (file: again, isVideo: isVideo);
    }
  }

  /// A short tick per photo/video, like WhatsApp (2026-10-10) -- together
  /// with what it stands for ([action]: its ring disappearing), and a
  /// little apart from the next, so several don't blur into one.
  Future<void> _ticks = Future<void>.value();
  void _tick([void Function()? action]) {
    _ticks = _ticks.then((_) async {
      if (mounted && action != null) {
        action();
        // Felt when it is SEEN: wait until the frame showing the change is
        // actually on screen (the phone may be busy preparing the next
        // photo), then vibrate.
        await WidgetsBinding.instance.endOfFrame;
      }
      await HapticFeedback.lightImpact();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
  }

  /// The tick of a sent photo/video, in the very frame it appears in the
  /// album (2026-10-12; before: when its ring went).
  /// The first one at once, each further one at least 150 ms after the
  /// previous, so they never overlap (decided 2026-10-11).
  DateTime _nextTickAt = DateTime(0);
  void _tickNow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = DateTime.now();
      final at = now.isAfter(_nextTickAt) ? now : _nextTickAt;
      _nextTickAt = at.add(const Duration(milliseconds: 150));
      final wait = at.difference(now);
      if (wait <= Duration.zero) {
        unawaited(HapticFeedback.lightImpact());
      } else {
        Future<void>.delayed(wait, HapticFeedback.lightImpact);
      }
    });
  }

  /// Photos leaving the album one by one, each with its tick, before the
  /// delete goes to the server (LocalChanges then keeps them hidden).
  final Set<String> _leaving = {};

  /// The sender and the album's admins may change a title (2026-10-17).
  bool _canEditCaption(MediaItem item) =>
      !_showingHidden && (item.senderId == supabase.auth.currentUser?.id || (_myStatus?.isSco ?? false));

  /// "Titel bearbeiten": returns the new title ('' = removed), null when
  /// cancelled or it failed (a friendly note then).
  Future<String?> _editCaption(MediaItem item, String? current) async {
    final t = SmileTexts.of(context);
    final controller = TextEditingController(text: current ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.captionEdit),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 200,
          minLines: 1,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: t.captionHint,
            // Delete it with one tap (2026-10-18) -- only when there is one.
            suffixIcon: (current ?? '').isEmpty
                ? null
                : IconButton(
                    icon: Icon(SmileIcons.delete, color: Theme.of(context).colorScheme.error),
                    tooltip: t.captionDelete,
                    onPressed: () => Navigator.of(context).pop(''),
                  ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.actionCancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(controller.text.trim()), child: Text(t.save)),
        ],
      ),
    );
    if (text == null || text == (current ?? '') || !mounted) return null;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.mediaService.setCaption(item.id, text.isEmpty ? null : text);
      unawaited(_load());
      return text;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(t.actionFailed(errorReasonIn(t, e)))));
      return null;
    }
  }

  /// Like WhatsApp (decided 2026-10-11): into the queue and the album at
  /// once; without a connection they wait there with a clock and go out by
  /// themselves later, even with Smile closed (UploadQueue).
  Future<void> _uploadFiles(List<XFile> picked, {List<String?>? captions}) async {
    // Videos at most as long as the Space's plan allows (2026-11-11): the
    // longer ones stay here.
    final max = await VideoLimit.forAlbum(widget.channelId);
    final keep = <int>[];
    for (final (i, file) in picked.indexed) {
      if (!await VideoLimit.tooLong(file, max)) keep.add(i);
    }
    if (keep.length < picked.length) {
      if (!mounted) return;
      final t = SmileTexts.of(context);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t.videoTooLongTitle),
          content: Text(t.videoTooLongText(max.inMinutes)),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.ok))],
        ),
      );
      picked = [for (final i in keep) picked[i]];
      if (captions != null) captions = [for (final i in keep) i < captions.length ? captions[i] : null];
      if (picked.isEmpty || !mounted) return;
    }
    setState(() {
      _errorMessage = null;
      _statusMessage = null;
    });
    var index = 0;
    await UploadQueue.instance.enqueue(
      widget.channelId,
      picked,
      captions: captions,
      beforeShow: (item) async {
        // Decode before it's ever shown: Image.memory doesn't paint anything
        // for the frame or two it takes to decode a several-MB original,
        // which otherwise reads as a black flash the instant you tap upload.
        // Only the newest few are on screen right away -- decoding all of a
        // big batch up front would just eat memory.
        final position = index++;
        final bytes = item.tileBytes;
        if (mounted && bytes != null && position >= picked.length - 3) {
          await precacheImage(MemoryImage(bytes), context);
        }
      },
    );
  }

  /// Sent: each swaps to the server's copy as soon as that is loaded --
  /// one clean handoff, no blurry step in between.
  bool _handingOver = false;
  Future<void> _handOver() async {
    if (_handingOver) return;
    _handingOver = true;
    try {
      for (var attempt = 0; attempt < 8; attempt++) {
        await _load();
        if (!mounted) return;
        if (!_pendingUploads.any((p) => p.done)) return;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      // A video still converting on the server (the fallback when the
      // phone couldn't) keeps its sharp frame until it's ready -- the sync
      // push brings it; photos don't wait any longer.
      for (final p in _pendingUploads.where((p) => p.done && !p.isVideo).toList()) {
        UploadQueue.instance.forget(p);
      }
    } catch (_) {
      // The sync push brings them anyway.
    } finally {
      _handingOver = false;
    }
  }

  void _toggleSelected(String id) {
    unawaited(Tips.markUsed(TipId.selectPhotos));
    setState(() {
      if (!_selectedIds.remove(id)) _selectedIds.add(id);
    });
    _remeasureStickyDate();
  }

  void _clearSelection() {
    setState(_selectedIds.clear);
    _remeasureStickyDate();
  }

  /// The selection bar changes the list's height: the floating date has to
  /// be measured again, or it sits on top of the inline one.
  void _remeasureStickyDate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateStickyDate();
    });
  }

  bool get _canSetCover {
    if (_showingHidden || _selectedIds.length != 1 || !(_myStatus?.isSco ?? false)) return false;
    final id = _selectedIds.first;
    return (_items ?? const []).any((item) => item.id == id && item.isReady);
  }

  Future<void> _setSelectedAsCover() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final mediaId = _selectedIds.first;
    final item = _items!.firstWhere((i) => i.id == mediaId);
    _clearSelection();
    // The photo is the cover at once, here and in every list (LocalChanges).
    final saved = await LocalChanges.instance.run(
      overrides: {
        if (item.thumbnailUrl != null)
          LocalChanges.albumCover(widget.channelId): LocalPicture.url(item.thumbnailUrl!, cacheKey: albumPhotoCacheKey(mediaId)),
      },
      commit: () => ObjectPictureService().setAlbumCoverPhoto(widget.channelId, mediaId),
      affects: tablesChanged({'channels'}, channelIds: {widget.channelId}),
    );
    if (saved) messenger.showSnackBar(SnackBar(content: SmileNamedText(t.coverSet(_shownName), names: [_shownName])));
  }

  /// Every photo/video of this view -- not the ones still on their way.
  List<String> get _selectableIds {
    final queued = _showingHidden ? const <String?>{} : _pendingUploads.map((p) => p.mediaItemId).toSet();
    return (_items ?? const <MediaItem>[])
        .where((i) => !_isGoneHere(i.id) && !queued.contains(i.id))
        .map((i) => i.id)
        .toList();
  }

  bool get _allSelected {
    final all = _selectableIds;
    return all.isNotEmpty && all.every(_selectedIds.contains);
  }

  /// "Alle" / "Keine" (decided 2026-10-11).
  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selectedIds.clear();
      } else {
        _selectedIds.addAll(_selectableIds);
      }
    });
    _remeasureStickyDate();
  }

  /// Like WhatsApp (decided 2026-10-11): "Für alle löschen" -- gone for
  /// everyone and from every Frame, permanently (delete-media) -- only
  /// when the caller may for every selected one (own photos, or the
  /// album's admin; the server checks too). "Für mich löschen" is the
  /// personal, reversible hide ("Ausgeblendet").
  /// [only]: one photo from the full-screen view (2026-11-15) instead of
  /// the marked ones. Whether it is gone (for everyone or for me).
  Future<bool> _deleteSelection({List<String>? only}) async {
    final t = SmileTexts.of(context);
    final myUserId = supabase.auth.currentUser?.id;
    final isSco = _myStatus?.isSco ?? false;
    final ids = only ?? _selectedIds.toList();
    final forEveryone =
        isSco || ids.every((id) => (_items ?? const <MediaItem>[]).any((i) => i.id == id && i.senderId == myUserId));
    final forMe = !_showingHidden;
    if (!forEveryone && !forMe) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t.deleteOnlyOwn)));
      return false;
    }
    final scheme = Theme.of(context).colorScheme;
    Widget option(String label, String? hint, bool value) => Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(value),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(label),
                if (hint != null)
                  Text(hint, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w400)),
              ],
            ),
          ),
        );
    // true = for everyone, false = for me.
    final everyone = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.deletePhotosTitle(ids.length)),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (forEveryone) option(t.deleteForEveryone, t.deleteForEveryoneHint, true),
            if (forMe) option(t.deleteForMe, t.deleteForMeHint, false),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.actionCancel)),
            ),
          ],
        ),
      ),
    );
    if (everyone == null || !mounted) return false;
    if (everyone) {
      unawaited(_deleteForEveryone(ids));
    } else {
      unawaited(_applyHideToggleToSelection(only: ids));
    }
    return true;
  }

  Future<void> _deleteForEveryone(List<String> ids) async {
    final failed = SmileTexts.of(context).deleteFailedShort;
    _clearSelection();
    // One after the other, each photo disappears with its own short tick,
    // like WhatsApp (2026-10-10).
    for (final id in ids) {
      _tick(() => setState(() => _leaving.add(id)));
    }
    await _ticks;
    // Gone at once; back with a message if the server says no.
    MediaActionResult? result;
    final saved = await LocalChanges.instance.run(
      overrides: {for (final id in ids) LocalChanges.mediaGone(id): _viewName},
      commit: () async => result = await widget.mediaService.deletePhotos(ids),
      affects: tablesChanged({'media_items', 'channels'}, channelIds: {widget.channelId}),
      failureText: failed,
    );
    // From here LocalChanges keeps them hidden -- or they come back.
    if (mounted) setState(() => _leaving.removeAll(ids));
    if (!saved || !mounted) return;
    final denied = result?.deniedIds ?? const [];
    LocalChanges.instance.drop(denied.map(LocalChanges.mediaGone));
    setState(() {
      _errorMessage = denied.isEmpty ? null : SmileTexts.of(context).photosNotDeleted(denied.length);
    });
    await _load();
  }

  /// The actions for the marked photos, each with its name, at the bottom
  /// (decided 2026-10-11) -- room at the top for "3 ausgewählt".
  Widget _selectionBar(SmileTexts t) {
    final scheme = Theme.of(context).colorScheme;
    Widget action(IconData icon, String label, VoidCallback onTap, {bool danger = false}) {
      final color = danger ? scheme.primary : scheme.onSurface;
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color),
                const SizedBox(height: 4),
                Text(label, style: TextStyle(fontSize: 12, color: color)),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            action(SmileIcons.selectAll, _allSelected ? t.selectNone : t.selectAll, _toggleSelectAll),
            if (_showingHidden) action(SmileIcons.unhide, t.actionUnhide, () => _applyHideToggleToSelection()),
            if (_canSetCover) action(SmileIcons.picture, t.coverShort, _setSelectedAsCover),
            // Out of Smile (2026-11-05).
            action(SmileIcons.forward, t.shareOutShort, _shareSelection),
            action(SmileIcons.saveToPhone, t.saveToPhoneShort, _saveSelection),
            action(SmileIcons.delete, t.actionDelete, () => _deleteSelection(), danger: true),
          ],
        ),
      ),
    );
  }

  List<MediaItem> get _selectedExportable =>
      (_items ?? const <MediaItem>[]).where((i) => _selectedIds.contains(i.id) && MediaExport.canExport(i)).toList();

  Future<void> _shareSelection() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final items = _selectedExportable;
    _clearSelection();
    if (items.isEmpty) return;
    messenger.showSnackBar(SnackBar(content: Text(t.preparing), duration: const Duration(seconds: 3)));
    final ok = await MediaExport.share(items);
    messenger.hideCurrentSnackBar();
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(t.shareFailed)));
  }

  /// Every photo and video shown here into the gallery, with progress.
  Future<void> _saveAlbum() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final items = (_items ?? const <MediaItem>[]).where((i) => !_isGoneHere(i.id) && MediaExport.canExport(i)).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (items.isEmpty) return;
    final confirmed = await showSmileConfirmDialog(
      context,
      title: t.saveAlbumTitle(items.length),
      message: t.saveAlbumMessage,
      confirmLabel: t.saveToPhoneShort,
    );
    if (!confirmed) return;
    final progress = ValueNotifier<int>(0);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(days: 1),
      content: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (_, done, _) => Text(t.saveProgress(done, items.length)),
      ),
    ));
    final saved = await MediaExport.saveToGallery(items, progress: (done, _) => progress.value = done);
    messenger.hideCurrentSnackBar();
    progress.dispose();
    messenger.showSnackBar(SnackBar(
      content: Text(saved == 0 ? t.saveFailed : saved == 1 ? t.savedOne : t.savedMany(saved)),
    ));
  }

  Future<void> _saveSelection() async {
    final t = SmileTexts.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final items = _selectedExportable;
    _clearSelection();
    if (items.isEmpty) return;
    messenger.showSnackBar(SnackBar(content: Text(t.preparing), duration: const Duration(seconds: 3)));
    final saved = await MediaExport.saveToGallery(items);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(saved == 0 ? t.saveFailed : saved == 1 ? t.savedOne : t.savedMany(saved)),
    ));
  }

  /// Which list a just-removed photo disappears from (normal or hidden).
  String get _viewName => _showingHidden ? 'hidden' : 'feed';

  bool _isGoneHere(String mediaId) =>
      _leaving.contains(mediaId) || LocalChanges.instance.text(LocalChanges.mediaGone(mediaId)) == _viewName;

  String get _shownName => albumNameOf(widget.channelId, _channelName);

  /// Non-destructive and personal: any channel member may hide/re-show any
  /// selected photo(s) for just their own Smile-App view. Same multi-select
  /// flow as delete (long-press, tap to add more), no confirmation dialog
  /// since it's fully reversible -- just an eye icon next to the trash icon.
  Future<void> _applyHideToggleToSelection({List<String>? only}) async {
    final ids = only ?? _selectedIds.toList();
    _clearSelection();
    final hiding = !_showingHidden;
    // Out of this list at once; back with a message if the server says no.
    MediaActionResult? result;
    final saved = await LocalChanges.instance.run(
      overrides: {for (final id in ids) LocalChanges.mediaGone(id): _viewName},
      commit: () async => result = hiding ? await widget.mediaService.hidePhotos(ids) : await widget.mediaService.unhidePhotos(ids),
      affects: tablesChanged({'media_items', 'media_item_hides', 'channels'}, channelIds: {widget.channelId}),
      failureText: hiding ? SmileTexts.of(context).hideFailedShort : SmileTexts.of(context).unhideFailedShort,
    );
    if (!saved || !mounted) return;
    final denied = result?.deniedIds ?? const [];
    LocalChanges.instance.drop(denied.map(LocalChanges.mediaGone));
    setState(() => _errorMessage = denied.isEmpty ? null : SmileTexts.of(context).photosNotPossible(denied.length));
    await _load();
  }

  /// Shown full screen: a ready photo, or a ready video that can play.
  bool _viewable(MediaItem item) => item.isReady && (!item.isVideo || item.displayUrl != null);

  /// Full screen at [item], swiping through every photo and video of the
  /// album like WhatsApp (2026-10-28, Ernst). [newestFirst] is the feed's
  /// order; the pager goes oldest to newest, so left means newer.
  Future<void> _openViewer(MediaItem item, List<MediaItem> newestFirst) async {
    final items = newestFirst.reversed.where(_viewable).toList();
    final index = items.indexWhere((e) => e.id == item.id);
    if (index < 0) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaPagerScreen(
          items: items,
          initialIndex: index,
          isFavorite: (item) => _favoriteFrames[item.id]?.isNotEmpty ?? false,
          onFavorite: _frames.isEmpty ? null : (item) => _toggleFavorite(item.id),
          onShowOnFrame: _frames.isEmpty ? null : (item) => _showOnFrame(item.id),
          canEditCaption: _canEditCaption,
          onEditCaption: _editCaption,
          onDelete: (item) => _deleteSelection(only: [item.id]),
        ),
      ),
    );
  }

  /// Builds the chat rows newest-first (for the `reverse: true` list),
  /// interleaving a centered date separator wherever the calendar day
  /// changes, and deciding per row whether to show the sender's
  /// avatar+name -- only at the *top* of a consecutive same-sender run
  /// (i.e. when the next *older* item, index i+1 in this newest-first
  /// list, belongs to someone else or doesn't exist), same convention
  /// WhatsApp itself uses. Built eagerly, not lazily, since both of these
  /// need to look at a row's older neighbor.
  List<Widget> _buildFeedRows(int pendingCount, List<MediaItem> visibleItems) {
    final myUserId = supabase.auth.currentUser?.id;
    final total = pendingCount + visibleItems.length;
    final queued = pendingCount == 0 ? const <QueuedUpload>[] : _pendingUploads;

    String? senderIdAt(int i) => i < pendingCount ? myUserId : visibleItems[i - pendingCount].senderId;
    DateTime createdAtAt(int i) => i < pendingCount ? queued[i].createdAt : visibleItems[i - pendingCount].createdAt;
    bool sameDay(DateTime a, DateTime b) {
      final la = a.toLocal();
      final lb = b.toLocal();
      return la.year == lb.year && la.month == lb.month && la.day == lb.day;
    }

    final rows = <Widget>[];
    for (var i = 0; i < total; i++) {
      // The tail (and, for a non-mine sender, the avatar+name label) only
      // belongs on the *first* (chronologically oldest, i.e. topmost on
      // screen) bubble of a consecutive same-sender run -- true for
      // pending uploads too, via the same senderIdAt helper (which
      // reports the caller's own id for a pending row).
      final olderSenderId = i + 1 < total ? senderIdAt(i + 1) : null;
      final isFirstInRun = olderSenderId != senderIdAt(i);

      if (i < pendingCount) {
        final pending = queued[i];
        final picture = _PhotoTile(bytes: pending.tileBytes);
        final still = pending.isVideo ? _VideoBadge(playable: false, child: picture) : picture;
        // Keyed by the queue item itself (stable across rebuilds) --
        // without a key, Flutter would tear this tile down and recreate
        // it on every sync-triggered rebuild instead of recognizing
        // it as unchanged.
        rows.add(_ChatRow(
          key: ValueKey('queued_${pending.id}'),
          isMine: true,
          showTail: isFirstInRun,
          aspectRatio: pending.aspectRatio,
          caption: pending.caption,
          time: pending.createdAt,
          // A clock until it is on the server (2026-10-12, like WhatsApp);
          // without a connection also slightly darker, with "Nicht senden".
          waiting: !pending.done,
          // Opens at once from the phone -- before it is on the server, too.
          onTap: () => _openQueued(pending),
          onCancelSend: pending.waiting ? () => unawaited(UploadQueue.instance.cancel(pending)) : null,
          photo: pending.waiting
              ? Stack(fit: StackFit.passthrough, children: [
                  still,
                  Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: 0.2))),
                ])
              : (pending.sure || pending.done)
                  ? still
                  : _UploadProgress(progress: pending.progress, child: picture),
        ));
      } else {
        final item = visibleItems[i - pendingCount];
        final previewBytes =
            item.previewDataUrl != null ? base64Decode(item.previewDataUrl!.split(',').last) : null;

        final Widget tile;
        if (!item.isReady && item.thumbnailUrl != null) {
          // Someone else's video still on its way (2026-12-21): its sharp
          // first frame, up before the video. Same cache key as the ready
          // tile below, so nothing changes when the video arrives.
          tile = CachedNetworkImage(
            key: _retryKey('${item.id}_grid', item.thumbnailUrl!),
            cacheManager: mediaImageCache,
            errorListener: (_) => _failedImages.add('${item.id}_grid'),
            cacheKey: '${item.id}_grid',
            imageUrl: item.thumbnailUrl!,
            fit: BoxFit.cover,
            fadeInDuration: Duration.zero,
            fadeOutDuration: Duration.zero,
            placeholder: (context, url) => const ColoredBox(color: Colors.black12),
            errorWidget: (context, url, error) => const ColoredBox(color: Colors.black12),
          );
        } else if (!item.isReady) {
          // Someone else's still-uploading/processing photo -- their
          // instant preview, no local full-quality bytes for this viewer.
          tile = _PhotoTile(bytes: previewBytes);
        } else {
          // A video's display URL is the MP4 itself -- only its poster
          // frame (thumbnail) is an image.
          final imageUrl = item.isVideo ? item.thumbnailUrl : item.thumbnailUrl ?? item.displayUrl;
          final Widget small = imageUrl != null
              ? CachedNetworkImage(
                  key: _retryKey('${item.id}_grid', imageUrl),
                  cacheManager: mediaImageCache,
                  errorListener: (_) => _failedImages.add('${item.id}_grid'),
                  // The URL itself carries a short-lived signed token that
                  // changes on every fetch -- key the disk cache on the
                  // stable media_item_id instead so a re-signed URL for
                  // the same photo still hits the cache.
                  cacheKey: '${item.id}_grid',
                  imageUrl: imageUrl,
                  fit: BoxFit.cover,
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
                  // Never the blurry preview (2026-12-21, Ernst): a calm
                  // empty area for the moment the real thumbnail loads.
                  placeholder: (context, url) => const ColoredBox(color: Colors.black12),
                  errorWidget: (context, url, error) => const ColoredBox(color: Colors.black12),
                )
              : previewBytes != null
                  ? Image.memory(previewBytes, fit: BoxFit.cover)
                  : const ColoredBox(color: Colors.black12);
          // A photo shows its full version in the bubble (2026-10-10): the
          // 400 px thumbnail looked blurry in the larger WhatsApp-like
          // bubbles. The thumbnail stands in until it's loaded (and
          // offline, if it never was); the full view then opens from cache.
          tile = !item.isVideo && item.displayUrl != null
              ? CachedNetworkImage(
                  key: _retryKey('${item.id}_display', item.displayUrl!),
                  cacheManager: mediaImageCache,
                  errorListener: (_) => _failedImages.add('${item.id}_display'),
                  cacheKey: '${item.id}_display',
                  imageUrl: item.displayUrl!,
                  fit: BoxFit.cover,
                  // Decoded at bubble size, not 2048 px -- memory.
                  memCacheWidth: 900,
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
                  placeholder: (context, url) => small,
                  errorWidget: (context, url, error) => small,
                )
              : small;
        }

        final isMine = item.senderId == myUserId;
        // Every channel, whatever its current member count, can grow --
        // an owner can invite more people at any time -- so there's no
        // stable "this is a 1:1, no label needed" case to special-case;
        // always label a received photo with who sent it.
        final showSenderInfo = !isMine && isFirstInRun;
        rows.add(_ChatRow(
          key: ValueKey(item.id),
          isMine: isMine,
          showSenderInfo: showSenderInfo,
          showTail: isFirstInRun,
          aspectRatio: item.aspectRatio,
          senderName: isMine ? null : item.senderLabel,
          senderAvatarUrl: isMine ? null : item.senderAvatarUrl,
          caption: item.caption,
          time: item.createdAt,
          // Still on its way: the same clock the sender sees (2026-12-21).
          waiting: !item.isReady,
          isSelected: _selectedIds.contains(item.id),
          // Delete works the same way in both views -- a hidden photo can
          // be deleted directly here instead of having to unhide it first.
          onLongPress: () => _toggleSelected(item.id),
          onTap: _selectionMode
              ? () => _toggleSelected(item.id)
              // Full screen, swiping through the album (2026-10-28).
              : _viewable(item)
                  ? () => _openViewer(item, visibleItems)
                  : null,
          photo: item.isVideo
              ? _VideoBadge(playable: item.isReady && item.displayUrl != null, child: tile)
              : tile,
        ));
      }

      final thisDate = createdAtAt(i);
      final olderExists = i + 1 < total;
      if (!olderExists || !sameDay(thisDate, createdAtAt(i + 1))) {
        // Keyed by calendar day (not the row index) so the same
        // GlobalKey identity survives across rebuilds -- _updateStickyDate
        // relies on that to keep measuring the right RenderBox.
        final dayKey = thisDate.toLocal().toIso8601String().substring(0, 10);
        final separatorKey = _dateSeparatorKeys.putIfAbsent(dayKey, () => GlobalKey());
        rows.add(_DateSeparator(key: separatorKey, date: thisDate));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    // Android back: first ends the selection or the hidden view, like the
    // arrow at the top, instead of leaving the album (2026-10-21, find 25).
    return PopScope(
      canPop: !_selectionMode && !_showingHidden,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectionMode) {
          _clearSelection();
        } else if (_showingHidden) {
          _toggleHiddenView();
        }
      },
      child: Scaffold(
      appBar: _selectionMode
          ? AppBar(
              leading: IconButton(icon: const Icon(SmileIcons.close), onPressed: _clearSelection),
              // In words (2026-10-11) -- the actions are in the bar below.
              title: SmileFitText(_allSelected ? t.allSelected(_selectedIds.length) : t.selectedCount(_selectedIds.length)),
            )
          : _showingHidden
              ? AppBar(
                  // Entering/leaving this view reads as real navigation (a
                  // sub-page, back arrow to leave) rather than a toggle --
                  // it no longer shares the eye icon with the per-tile
                  // hide/unhide action, which was confusing (same icon,
                  // opposite meaning in each context).
                  leading: IconButton(icon: const Icon(SmileIcons.back), onPressed: _toggleHiddenView),
                  title: SmileFitText(t.hiddenPhotos),
                )
              : AppBar(
                  leading: IconButton(icon: const Icon(SmileIcons.back), onPressed: () => Navigator.of(context).maybePop()),
                  titleSpacing: 0,
                  // WhatsApp pattern: tapping the album's icon + name opens
                  // its info page (people, shares, frames).
                  title: Tooltip(
                    message: t.albumInfo,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(SmileRadius.m),
                      onTap: _openInfo,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                        child: Row(
                          children: [
                            albumCover(widget.channelId, _shownName, _covers, size: 36),
                            const SizedBox(width: SmileSpacing.m),
                            // "Tippen für Infos und Personen" (2026-11-26): the way
                            // to the info page was only known to those who knew.
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SmileFitText(_shownName, minScale: 0.72),
                                  _headerLine(t),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  actions: [
                    // The album as a slideshow, like on a Frame (2026-10-11).
                    if ((_items ?? const <MediaItem>[]).any((i) => i.isReady))
                      IconButton(key: _slideshowKey, icon: const Icon(SmileIcons.slideshow), tooltip: t.playSlideshow, onPressed: _playSlideshow),
                    // ⋮ like on every page (2026-10-16).
                    PopupMenuButton<VoidCallback>(
                      icon: const Icon(SmileIcons.more),
                      tooltip: t.moreOptions,
                      onSelected: (action) => action(),
                      // In sections (2026-12-10): the Frame symbol moved in
                      // here, so the album's name and its line have room.
                      itemBuilder: (context) => [
                        ..._menuSection(t.menuSectionAlbum, first: true),
                        _menuItem(SmileIcons.album, t.albumInfo, _openInfo),
                        if (_canInvite) _menuItem(SmileIcons.invite, t.inviteToAlbum, _invitePerson),
                        if (_frames.isNotEmpty || _albumFrames.isNotEmpty) ...[
                          ..._menuSection(t.menuSectionFrame),
                          _menuItem(
                            SmileIcons.frame,
                            _albumFrames.length == 1
                                ? t.showOnNamedFrame(frameNameOf(_albumFrames.single.frameId, _albumFrames.single.frameName))
                                : t.showOnMyFrame,
                            _showOnPreferredFrame,
                          ),
                          if (_frames.isNotEmpty) _menuItem(SmileIcons.controls, t.openRemote, _openFrame),
                        ],
                        ..._menuSection(t.menuSectionPhotos),
                        _menuItem(SmileIcons.hide, t.showHiddenMenu, _toggleHiddenView),
                        // The whole album into the gallery (2026-11-05).
                        _menuItem(SmileIcons.saveToPhone, t.saveAlbum, _saveAlbum),
                      ],
                    ),
                  ],
                ),
      bottomNavigationBar: _selectionMode ? _selectionBar(t) : null,
      floatingActionButton: _selectionMode || _showingHidden || _myStatus == null
          ? null
          : _myStatus!.isMember
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // Camera above "+" (decided 2026-10-08): a short choice
                    // between photo and video. "+" stays the main button --
                    // most photos for a Frame already exist.
                    FloatingActionButton.small(
                      heroTag: null,
                      tooltip: t.captureInAlbum,
                      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      onPressed: _chooseCapture,
                      child: const Icon(SmileIcons.camera),
                    ),
                    const SizedBox(height: 12),
                    // With a word (2026-11-26): a bare "+" said nothing.
                    FloatingActionButton.extended(
                      heroTag: null,
                      tooltip: t.addMedia,
                      onPressed: _pickAndUpload,
                      icon: const Icon(SmileIcons.add),
                      label: Text(t.addMediaShort),
                    ),
                  ],
                )
              : FloatingActionButton.extended(
                  heroTag: null,
                  // Only a Space-shared viewer (never a plain member, that
                  // branch above already covers them) ever lands here --
                  // requesting posting rights for themselves, the other
                  // symmetric half of album_info_screen.dart's
                  // "Person einladen".
                  onPressed: _isRequestingMembership
                      ? null
                      : (_myStatus!.pendingRequestId != null ? _withdrawMembershipRequest : _requestMembership),
                  icon: _isRequestingMembership
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(_myStatus!.pendingRequestId != null ? SmileIcons.pending : SmileIcons.invite),
                  label: Text(_myStatus!.pendingRequestId != null ? t.requestSent : t.requestMembership),
                ),
      body: _items == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_statusMessage != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(_statusMessage!, style: Theme.of(context).textTheme.bodySmall),
                  ),
                if (_errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                Expanded(
                  child: Builder(builder: (context) {
                    final pendingCount = _showingHidden ? 0 : _pendingUploads.length;
                    final pendingIds = _pendingUploads.map((p) => p.mediaItemId).toSet();
                    // A row already covered by a local pending tile (this
                    // device's own not-yet-ready upload) is skipped here --
                    // otherwise it'd render twice: once at full local
                    // quality via the pending tile, once blurry via its
                    // server-side preview. Never applies in the hidden view.
                    final visibleItems = (_showingHidden
                            ? _items!
                            : _items!.where((item) => !pendingIds.contains(item.id)))
                        .where((item) => !_isGoneHere(item.id))
                        // Still not ready after an hour: a send that broke
                        // off -- it never becomes anything (2026-10-12).
                        .where((item) => item.isReady || DateTime.now().difference(item.createdAt) < const Duration(hours: 1))
                        // Never blurry (2026-12-21): someone else's photo
                        // or video shows once its sharp picture is there --
                        // a video's first frame comes up before the video.
                        .where((item) => item.isReady || item.thumbnailUrl != null)
                        .toList();
                    if (visibleItems.isEmpty && pendingCount == 0) {
                      return RefreshIndicator(
                        onRefresh: _refreshAll,
                        child: ListView(
                          children: [
                            const SizedBox(height: 160),
                            SmileEmptyState(
                              icon: _showingHidden ? SmileIcons.hide : SmileIcons.album,
                              title: _showingHidden ? t.hiddenPhotosEmpty : t.feedEmptyTitle,
                              message: !_showingHidden && (_myStatus?.isMember ?? false) ? t.feedEmptyMemberHint : null,
                            ),
                          ],
                        ),
                      );
                    }
                    return Stack(
                      key: _feedStackKey,
                      children: [
                        RefreshIndicator(
                          onRefresh: _refreshAll,
                          child: ListView(
                            // Index 0 is the newest thing (a pending upload
                            // if any, else the newest ready item -- same
                            // order the old grid used) and `reverse: true`
                            // paints index 0 at the *bottom* -- so without
                            // reordering anything, this reads top(oldest)
                            // to bottom(newest), scrolled to the newest
                            // message, exactly like a chat. Built eagerly
                            // (not `.builder`) since the date-separator and
                            // avatar-run grouping below need to look at
                            // neighboring items -- fine at this app's real
                            // scale (the feed already loads full history
                            // up front, see media_service.dart).
                            controller: _scrollController,
                            reverse: true,
                            // Extra bottom clearance (visual top, since
                            // reverse:true puts the newest item there) so the
                            // newest message can scroll fully clear of the
                            // FloatingActionButton instead of sitting under
                            // it -- the Scaffold doesn't reserve this space
                            // automatically, only when the FAB is actually
                            // showing (hidden during selection/hidden view).
                            // On tablets the chat runs in a centred column
                            // (2026-12-12), see SmileReadableWidth.
                            padding: EdgeInsets.fromLTRB(
                              SmileReadableWidth.side(context),
                              8,
                              SmileReadableWidth.side(context),
                              // + the system navigation bar: the feed runs
                              // underneath it (edge-to-edge), the FABs don't.
                              MediaQuery.paddingOf(context).bottom +
                                  (_selectionMode || _showingHidden ? 8 : (_myStatus?.isMember ?? false) ? 144 : 88),
                            ),
                            children: _buildFeedRows(pendingCount, visibleItems),
                          ),
                        ),
                        // WhatsApp's own floating date header -- see
                        // _updateStickyDate's doc comment for why this is a
                        // plain overlay rather than a sliver-pinned header.
                        if (_stickyDate != null)
                          Positioned(
                            top: 8,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                opacity: _scrolling ? 1 : 0,
                                duration: const Duration(milliseconds: 250),
                                child: Center(child: _DateSeparator(date: _stickyDate!, floating: true)),
                              ),
                            ),
                          ),
                      ],
                    );
                  }),
                ),
              ],
            ),
    ),
    );
  }
}

/// A photo whose real, server-processed thumbnail isn't in hand yet: either
/// this device's own upload (the actual locally-picked bytes, full quality)
/// or another member's still-processing photo (their tiny server-generated
/// preview). Deliberately no spinner or dimming -- it's meant to read as "a
/// photo", not "a photo that's loading", so the later swap to the real
/// `CachedNetworkImage` goes unnoticed. `bytes` is null only if a remote
/// preview failed to generate.
/// A photo or video still on its way: its own progress ring on the
/// picture, like WhatsApp (2026-10-10) -- instead of a spinner on the
/// button that blocked sending more.
class _UploadProgress extends StatelessWidget {
  const _UploadProgress({required this.child, this.progress});

  final Widget child;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: 0.25))),
        Positioned.fill(
          child: Center(
            child: Container(
              width: 48,
              height: 48,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 3,
                color: Colors.white,
                backgroundColor: progress == null ? null : Colors.white24,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.bytes});

  final Uint8List? bytes;

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    final image = data != null ? Image.memory(data, fit: BoxFit.cover) : const ColoredBox(color: Colors.black12);
    // Runs once per tile identity (same key -> TweenAnimationBuilder doesn't
    // re-animate on later rebuilds, only the first time this tile mounts),
    // fading the already-decoded image in instead of it just popping into
    // place the instant it's inserted.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 250),
      builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
      child: image,
    );
  }
}

/// One chat-style row, WhatsApp-style: the photo sits inside a rounded,
/// colored "frame" (a speech-bubble-like container, not a plain
/// borderless tile) with the time overlaid at its bottom-right corner.
/// The photo itself keeps its original aspect ratio (fit within a
/// bounding box) instead of always being cropped to a square. The
/// caller's own bubbles align right with no avatar/name column at all;
/// everyone else's align left with a fixed avatar gutter, separate from
/// the bubble itself -- the avatar+name (`showSenderInfo`) and the
/// speech-bubble tail (`showTail`) both only actually render on the
/// *first* (topmost, chronologically oldest) bubble of a consecutive
/// same-sender run (decided by the caller, `_buildFeedRows`), same
/// convention WhatsApp itself uses -- but the avatar gutter's width is
/// always reserved so continuation bubbles still line up underneath.
/// A play symbol over a video's poster frame -- videos are tiles like
/// photos, tapping one plays it full-screen (VideoPlayerScreen).
class _VideoBadge extends StatelessWidget {
  const _VideoBadge({required this.child, this.playable = true});

  final Widget child;

  /// False while the video can't be played yet (still going up, or still
  /// being prepared on the server): the play sign is only faint then
  /// (2026-10-10), so it doesn't look like a button.
  final bool playable;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Center(child: Icon(SmileIcons.play, size: 56, color: playable ? Colors.white70 : Colors.white24)),
      ],
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({
    super.key,
    required this.isMine,
    required this.photo,
    this.showSenderInfo = true,
    this.showTail = true,
    this.senderName,
    this.senderAvatarUrl,
    this.time,
    this.aspectRatio,
    this.isSelected = false,
    this.onTap,
    this.onLongPress,
    this.waiting = false,
    this.onCancelSend,
    this.caption,
  });

  final bool isMine;

  /// The photo's title (2026-10-17): under it, inside the bubble.
  final String? caption;
  /// Waiting for a connection to be sent: a clock next to the time.
  final bool waiting;
  /// "Nicht senden" in its menu (three dots), while it waits.
  final VoidCallback? onCancelSend;
  final Widget photo;
  // Any channel, however many members it has right now, can grow (an
  // owner can invite more people at any time) -- so a received photo
  // always gets a name/avatar gutter reserved, even in what's currently
  // a two-person channel. Only the *first* bubble of a consecutive
  // same-sender run actually shows the avatar+name (see `showTail`'s
  // doc comment); continuation bubbles still reserve the gutter so they
  // stay aligned under the one that does show it.
  final bool showSenderInfo;
  // The speech-bubble pointer -- only the first bubble of a consecutive
  // same-sender run gets one (mine included), not every single bubble.
  final bool showTail;
  final String? senderName;
  final String? senderAvatarUrl;
  final DateTime? time;
  // width/height, if known -- null (not yet processed, or decode failed)
  // falls back to a square.
  final double? aspectRatio;
  final bool isSelected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  static const _avatarGutterWidth = 36.0;
  static const _cornerRadius = 16.0;
  // The tail sticks out *sideways* from the bubble's top corner (right of
  // it for mine, left of it for others) by (tailWidth - tailOverlap); the
  // remaining `tailOverlap` px are painted *inside* the bubble's own fill
  // area so the two shapes' edges merge into one solid region instead of
  // needing a hairline-precise abutment (which anti-aliasing on two
  // separately-painted shapes can never quite guarantee). It stays fully
  // within the bubble's own vertical span (top: 0 to tailHeight), so --
  // unlike the earlier above-the-bubble version -- it never overflows into
  // the row above and needs no extra top clearance for that.
  static const _tailWidth = 10.0;
  static const _tailHeight = 13.0;
  static const _tailOverlap = 4.0;
  static const _mineFrame = Color(0xFFC9574C);

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  /// Like WhatsApp (decided 2026-10-10, variant D): three fixed shapes
  /// instead of each photo's exact ratio, which made photos of the same
  /// camera come out in different widths. Landscape wide (4:3), portrait
  /// narrower (3:4), roughly square ones square -- the picture is cropped
  /// to fit (BoxFit.cover); tapping it shows the whole photo.
  ///
  /// On tablets (2026-12-12) the same shapes, larger: the chat column there
  /// is 760 wide, the phone sizes looked lost in it.
  Size _photoBoxSize(BuildContext context) {
    final ratio = aspectRatio ?? 1.0;
    final scale = SmileReadableWidth.isWide(context) ? 1.7 : 1.0;
    if (ratio > 1.1) return Size(264 * scale, 198 * scale); // 4:3
    if (ratio < 0.9) return Size(210 * scale, 280 * scale); // 3:4
    return Size(236 * scale, 236 * scale);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Own bubbles get a muted coral frame, others a neutral one -- the
    // "mine vs. theirs" split WhatsApp uses (there green vs. grey).
    // 2026-10-27, Ernst: the dark coral tint read as brown; variant B.
    final frameColor = isMine ? _mineFrame : theme.colorScheme.surfaceContainerHigh;
    final photoSize = _photoBoxSize(context);

    // The tail-side *top* corner is left sharp only when a tail is
    // actually shown, so the painted triangle sits flush against it --
    // a continuation bubble (no tail) stays fully rounded on all sides.
    final borderRadius = BorderRadius.only(
      topLeft: Radius.circular(showTail && !isMine ? 0 : _cornerRadius),
      topRight: Radius.circular(showTail && isMine ? 0 : _cornerRadius),
      bottomLeft: const Radius.circular(_cornerRadius),
      bottomRight: const Radius.circular(_cornerRadius),
    );

    final frame = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: frameColor, borderRadius: borderRadius),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
      Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: photoSize.width,
              height: photoSize.height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  photo,
                  if (isSelected)
                    Container(
                      color: Colors.black45,
                      alignment: Alignment.topRight,
                      padding: const EdgeInsets.all(4),
                      child: const Icon(SmileIcons.selected, color: Colors.white),
                    ),
                ],
              ),
            ),
          ),
          if (time != null)
            Positioned(
              bottom: 6,
              right: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (waiting) ...[
                      const Icon(SmileIcons.waiting, color: Colors.white, size: 12),
                      const SizedBox(width: 3),
                    ],
                    Text(_formatTime(time!), style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ],
                ),
              ),
            ),
          if (onCancelSend != null)
            Positioned(
              top: 2,
              right: 2,
              child: PopupMenuButton<void>(
                icon: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), shape: BoxShape.circle),
                  child: const Icon(SmileIcons.more, color: Colors.white, size: 18),
                ),
                itemBuilder: (context) => [
                  PopupMenuItem<void>(onTap: onCancelSend, child: Text(SmileTexts.of(context).dontSend)),
                ],
              ),
            ),
        ],
      ),
          // The title under the photo, like WhatsApp (2026-10-17).
          if (caption != null && caption!.isNotEmpty)
            SizedBox(
              width: photoSize.width,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
                child: Text(
                  caption!,
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14.5, height: 1.35, color: isMine ? Colors.white : null),
                ),
              ),
            ),
        ],
      ),
    );

    // The speech-bubble "pointer" -- a small triangle sticking out
    // *sideways* from the bubble's top corner (right for mine, left for
    // others'), same fill color as the frame, tip pointing toward that
    // side (not upward) so it reads as "this bubble belongs to that
    // side" rather than as a spike above the bubble. Positioned so
    // `_tailOverlap` px of it sit *inside* the frame's own bounds (see
    // the constants' doc comment) instead of trying to align two
    // separate shapes edge-to-edge.
    final bubble = GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: showTail
          ? Stack(
              clipBehavior: Clip.none,
              children: [
                frame,
                Positioned(
                  top: 0,
                  right: isMine ? -(_tailWidth - _tailOverlap) : null,
                  left: isMine ? null : -(_tailWidth - _tailOverlap),
                  child: CustomPaint(
                    size: const Size(_tailWidth, _tailHeight),
                    painter: _BubbleTailPainter(color: frameColor, pointRight: isMine, overlap: _tailOverlap),
                  ),
                ),
              ],
            )
          : frame,
    );

    // The tail now stays within the bubble's own vertical bounds (see
    // above), so it needs no extra top clearance -- a plain constant gap
    // between consecutive rows, same as any continuation bubble.
    const topPadding = 4.0;

    if (isMine) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, topPadding, 12, 4),
        child: Align(alignment: Alignment.centerRight, child: bubble),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, topPadding, 12, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Fixed-width gutter, populated only at the top of a run --
          // reserving the space either way keeps continuation bubbles
          // aligned under it instead of sliding left.
          SizedBox(
            width: _avatarGutterWidth,
            child: showSenderInfo ? SmileAvatar(name: senderName ?? '', avatarUrl: senderAvatarUrl, size: 32) : null,
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showSenderInfo)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4, left: 2),
                  child: Text(
                    senderName ?? '',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              bubble,
            ],
          ),
        ],
      ),
    );
  }
}

/// A small flag-shaped tail attached at the bubble's sharp top corner,
/// pointing sideways. `overlap` px of it sit *inside* the bubble's own
/// fill area (see `_ChatRow._tailOverlap`'s doc comment); the corner
/// point itself (where the bubble's own straight top edge and this
/// shape meet) sits at local x = `overlap` (mine) / `width - overlap`
/// (others) -- exactly where the bubble's real corner is, not at the
/// embedded shape's own edge -- so the top segment from there to the
/// bubble's edge is perfectly flat and colinear with the bubble's own
/// top, instead of the diagonal starting early and looking chamfered/
/// not-quite-flush against the bubble. Only the two diagonals actually
/// converging on the sideways tip are genuinely visible.
class _BubbleTailPainter extends CustomPainter {
  _BubbleTailPainter({required this.color, required this.pointRight, required this.overlap});

  final Color color;
  final bool pointRight;
  final double overlap;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final path = Path();
    // Like WhatsApp (Ernst 2026-10-27): the top edge runs straight on from
    // the bubble's top edge out to the point, the slant goes back down to
    // the bubble's side.
    if (pointRight) {
      path.moveTo(0, 0);
      path.lineTo(size.width, 0);
      path.lineTo(overlap, size.height);
      path.lineTo(0, size.height);
    } else {
      path.moveTo(size.width, 0);
      path.lineTo(0, 0);
      path.lineTo(size.width - overlap, size.height);
      path.lineTo(size.width, size.height);
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BubbleTailPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.pointRight != pointRight || oldDelegate.overlap != overlap;
}

/// A centered date pill between two days' worth of messages -- "Heute" /
/// "Gestern" / `dd.MM.yyyy`, same convention WhatsApp uses to break up
/// its own chat history.
class _DateSeparator extends StatelessWidget {
  const _DateSeparator({super.key, required this.date, this.floating = false});

  final DateTime date;
  // The overlay copy pinned at the top of the feed (see
  // _updateStickyDate) gets a subtle shadow so it visually lifts above
  // the scrolling content behind it -- the plain inline copies further
  // down the feed don't need that, they already sit in the normal flow.
  final bool floating;

  bool _isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  String _label(BuildContext context) {
    final t = SmileTexts.of(context);
    final local = date.toLocal();
    final now = DateTime.now();
    if (_isSameDay(local, now)) return t.dateToday;
    if (_isSameDay(local, now.subtract(const Duration(days: 1)))) return t.dateYesterday;
    return DateFormat(t.dateNumericPattern, Localizations.localeOf(context).toLanguageTag()).format(local);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
            boxShadow: floating
                ? [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 6, offset: const Offset(0, 2))]
                : null,
          ),
          child: Text(_label(context), style: theme.textTheme.bodySmall),
        ),
      ),
    );
  }
}

/// "Auf welchem Frame zeigen?" -- the first time with several Frames.
class _FramePickSheet extends StatefulWidget {
  const _FramePickSheet({required this.frames});

  final List<({String frameId, String frameName, String? avatarPath, String spaceName})> frames;

  @override
  State<_FramePickSheet> createState() => _FramePickSheetState();
}

class _FramePickSheetState extends State<_FramePickSheet> {
  late String _picked = widget.frames.first.frameId;
  bool _remember = true;

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SmileSpacing.l, 0, SmileSpacing.l, SmileSpacing.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.pickFrameToShow, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: SmileSpacing.s),
            RadioGroup<String>(
              groupValue: _picked,
              onChanged: (v) => setState(() => _picked = v ?? _picked),
              child: Column(
                children: [
                  for (final f in widget.frames)
                    RadioListTile<String>(
                      value: f.frameId,
                      title: Text(frameNameOf(f.frameId, f.frameName)),
                      subtitle: f.spaceName.isEmpty ? null : Text(f.spaceName),
                    ),
                ],
              ),
            ),
            CheckboxListTile(
              value: _remember,
              onChanged: (v) => setState(() => _remember = v ?? true),
              title: Text(t.rememberFrame),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            const SizedBox(height: SmileSpacing.s),
            FilledButton(
              onPressed: () => Navigator.of(context).pop((frameId: _picked, remember: _remember)),
              child: Text(t.showOnFrameButton),
            ),
          ],
        ),
      ),
    );
  }
}
