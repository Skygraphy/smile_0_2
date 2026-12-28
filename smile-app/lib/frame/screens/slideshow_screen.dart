import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:smile_design_system/smile_design_system.dart';

import '../services/heartbeat_service.dart';
import '../services/live_share.dart';
import '../services/media_cache_store.dart';
import '../services/media_cache_sync.dart';
import '../services/push_service.dart';
import '../services/push_sync_signal.dart';
import '../services/frame_chime.dart';
import '../services/frame_language.dart';
import '../services/sync_service.dart';
import 'swipe_dust.dart';
import 'video_slide.dart';

/// The Frame's actual display. What it plays and how comes from the app
/// (the Frame's row, migrations/0031 and 0075): one album, all albums in
/// turn or the newest photos; order, display time, end of the round, clock,
/// sender, Nachtruhe. What the person in front of it may do is its control
/// level: a tap brings up big buttons for exactly that (2026-10-14) --
/// on level 1 ("Nur zuschauen") a tap does nothing. The app's remote
/// control reaches it as push commands (PushSyncSignal.onCommand).
///
/// Renders only from the local cache; syncing (get-media-batch, download,
/// evict) is a separate periodic concern layered on top, so the display
/// never blocks on network and stays up fully offline once something is
/// cached.
class SlideshowScreen extends StatefulWidget {
  SlideshowScreen({
    super.key,
    SyncService? syncService,
    MediaCacheStore? cacheStore,
    HeartbeatService? heartbeatService,
    PushService? pushService,
    this.onUnpaired,
  })  : syncService = syncService ?? SyncService(),
        cacheStore = cacheStore ?? MediaCacheStore(),
        heartbeatService = heartbeatService ?? HeartbeatService(),
        pushService = pushService ?? PushService();

  final SyncService syncService;
  final MediaCacheStore cacheStore;

  /// This Frame was deleted (its Space was deleted) -- credentials are
  /// already cleared; StartupGate re-checks and shows pairing again.
  final VoidCallback? onUnpaired;
  final HeartbeatService heartbeatService;
  final PushService pushService;

  @override
  State<SlideshowScreen> createState() => _SlideshowScreenState();
}

class _SlideshowScreenState extends State<SlideshowScreen> with WidgetsBindingObserver {
  static const _syncInterval = Duration(minutes: 2);
  static const _window = MethodChannel('smile/frame_window');

  /// The shown album's photos and every album's (for "Aktuelles", "Alle
  /// Alben im Wechsel" and a photo sent from the remote control).
  List<CachedMediaEntry> _albumEntries = [];
  List<CachedMediaEntry> _allEntries = [];

  /// What actually plays, in order -- built from the two above and the
  /// settings (_rebuildPlaylist).
  List<CachedMediaEntry> _playlist = [];
  FrameSettingsInfo? _settings;
  String? _cacheDirPath;
  String? _currentChannelId;
  List<AssignedChannel> _assignedChannels = [];
  String? _fcmToken;
  int _currentIndex = 0;
  Timer? _syncTimer;
  Timer? _advanceTimer;

  // Zooming with two fingers (2026-11-15, Ernst): the slideshow waits while
  // a photo is zoomed or fingers are on it; a tap -- or a minute without a
  // touch -- glides back to the whole photo, then it goes on.
  final _zoomOut = ValueNotifier<int>(0);

  void _zoomOutNow() => _zoomOut.value++;
  bool _zoomHolding = false;
  int _zoomSlide = -1;
  Timer? _zoomIdle;

  // Zoom switched off mid-hold must not leave the slideshow waiting.
  bool get _zoomHeld => _controls.zoom && _zoomHolding && _zoomSlide == _slideNumber;

  void _onZoomHold(bool holding, int slide) {
    if (!mounted) return;
    setState(() {
      _zoomHolding = holding;
      _zoomSlide = slide;
    });
    if (holding) {
      _advanceTimer?.cancel();
      _armZoomIdle();
    } else {
      _zoomIdle?.cancel();
      _restartAdvanceTimer();
    }
  }

  void _armZoomIdle() {
    _zoomIdle?.cancel();
    _zoomIdle = Timer(const Duration(minutes: 1), _zoomOutNow);
  }
  // Offline, the next attempt comes much sooner than the regular 2 minutes,
  // so album switching is back right after WLAN returns (2026-10-09).
  Timer? _offlineRetryTimer;
  static const _offlineRetryInterval = Duration(seconds: 10);
  bool _loadedOnce = false;
  // Revoked in the Smile-App -- the cache is already wiped (SyncService),
  // this just swaps the whole screen for a notice. Keeps syncing on the
  // usual timer/push, so "Wieder aktivieren" brings it straight back.
  bool _deactivated = false;
  // No server contact for longer than SyncService.maxOffline: photos are
  // wiped (see there); shown as a notice until the Frame is online again.
  bool _offlineExpired = false;
  // Decrypted photos (CacheCipher) -- a few kept in memory so paging back
  // and forth and the grid don't decrypt the same file over and over.
  final Map<String, Future<Uint8List?>> _decrypted = {};
  Timer? _missRetry;
  bool _showGrid = false;
  Timer? _gridTimeout;

  // --- Controls (2026-10-14) ------------------------------------------
  bool _paused = false;
  bool _barVisible = false;
  Timer? _hideBar;

  /// "Neueste": the newest 20 of all albums, newest first, for one round.
  bool _newestRound = false;

  /// "Lieblingsbilder": all of them, newest marked first, for one round.
  bool _favoritesRound = false;

  /// The Frame's Lieblingsbilder (server, newest marked first) -- see
  /// _favoriteIds for what is shown, marks not yet sent included.
  List<String> _favorites = const [];

  /// The big heart after a tap on "Merken": true marked, false taken back.
  bool? _heartFlash;
  Timer? _hideHeart;

  /// A photo the remote control asked for that isn't in the playlist: shown
  /// until the next move.
  CachedMediaEntry? _spotlight;
  String? _pendingShowId;

  /// "Neu von Roman" over a photo that just arrived.
  String? _newFrom;

  /// How many the next "Neueste" round plays -- null = 20 (the button).
  int? _newestCount;
  Timer? _hideNewFrom;
  Set<String>? _knownIds;

  /// Albums this Frame already had. An album newly put on the Frame comes
  /// in silently, like the first fill -- its photos are not "neu", only new
  /// here (Ernst 2026-11-29, testsuite ch06).
  Set<String>? _knownChannels;

  /// The last full sync was still the first fill (see _apply).
  bool _justFilled = false;

  int _shuffleSeed = DateTime.now().millisecondsSinceEpoch;

  // --- Clock and Nachtruhe --------------------------------------------
  Timer? _minuteTimer;
  DateTime _now = DateTime.now();
  bool _quiet = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enterImmersiveMode();
    // Auto-pin/Home-role-request on start and resume are deliberately
    // disabled during development (2026-09-07) -- see MainActivity.kt.
    // A data push nudges the already-running sync loop immediately,
    // bypassing the 2-minute foreground poll interval.
    PushSyncSignal.onSyncRequested = () => unawaited(_sync());
    // Just switched on (within 10 minutes of the tablet's start): the
    // managers hear the Frame runs again (2026-11-05).
    unawaited(_window.invokeMethod<int>('uptimeMs').then((ms) {
      if (ms != null && ms < const Duration(minutes: 10).inMilliseconds) widget.syncService.justBooted = true;
    }).catchError((Object _) {}));
    PushSyncSignal.onCommand = _onCommand;
    PushSyncSignal.onSettings = (json) => _applySettings(FrameSettingsInfo.fromJson(json));
    PushSyncSignal.onLive = _onLive;
    widget.syncService.onEarlyResult = _applyEarly;
    _minuteTimer = Timer.periodic(const Duration(seconds: 15), (_) => _tickClock());
    _init();
  }

  // Hides the status bar and navigation-gesture hint -- this is a dedicated
  // display, not a regular tablet UI. Must be re-applied on resume: Android
  // can bring the system bars back on focus changes.
  void _enterImmersiveMode() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _enterImmersiveMode();
    }
  }

  Future<void> _init() async {
    _cacheDirPath = await widget.cacheStore.resolvedDirectoryPath();
    // Decrypted playback copies left behind by a crash mid-video.
    await widget.cacheStore.clearPlaybackFiles();
    _fcmToken = await widget.pushService.getToken();
    await _loadFromCacheImmediately();
    unawaited(_sync());
    _syncTimer = Timer.periodic(_syncInterval, (_) => _sync());
  }

  @override
  void dispose() {
    _missRetry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    PushSyncSignal.onSyncRequested = null;
    PushSyncSignal.onCommand = null;
    PushSyncSignal.onSettings = null;
    PushSyncSignal.onLive = null;
    widget.syncService.onEarlyResult = null;
    _syncTimer?.cancel();
    _advanceTimer?.cancel();
    _zoomIdle?.cancel();
    _zoomOut.dispose();
    _remind?.cancel();
    _easyResume?.cancel();
    _easyFlashTimer?.cancel();
    _soundChoiceTimer?.cancel();
    _soundNoteTimer?.cancel();
    _countdown?.cancel();
    _offlineRetryTimer?.cancel();
    _hideBar?.cancel();
    _hideNewFrom?.cancel();
    _hideHeart?.cancel();
    _gridTimeout?.cancel();
    _minuteTimer?.cancel();
    if (_quiet) unawaited(_window.invokeMethod<void>('setDim', false).catchError((Object _) {}));
    if (_rotating == true) unawaited(_window.invokeMethod<void>('setOrientation', 'system').catchError((Object _) {}));
    super.dispose();
  }

  /// "Bild dreht sich mit dem Frame" (2026-10-17): by the motion sensor,
  /// also when the tablet's auto-rotate is off; otherwise the system's rule.
  bool? _rotating;

  void _updateRotation() {
    final want = _settings?.rotateWithDevice;
    if (want == null || want == _rotating) return;
    _rotating = want;
    unawaited(_window.invokeMethod<void>('setOrientation', want ? 'sensor' : 'system').catchError((Object _) {}));
  }

  Future<void> _loadFromCacheImmediately() async {
    // Show whatever's already on disk before the first network round-trip
    // completes -- offline-first, no blank screen while waiting on sync.
    if (await widget.syncService.isOfflineExpired()) {
      if (mounted) setState(() => _offlineExpired = true);
      return;
    }
    // Only the album shown last: the cache holds all of the Frame's albums.
    final cached = await widget.syncService.cachedShownEntries();
    if (!mounted || cached.isEmpty) return;
    setState(() {
      _albumEntries = cached..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      _rebuildPlaylist();
      _loadedOnce = true;
    });
    _restartAdvanceTimer();
  }

  Future<void> _sync() async {
    debugPrint('SmileFrameTiming: sync start');
    final result = await widget.syncService.sync(fcmToken: _fcmToken);
    if (!mounted) return;
    if (result.unpaired) {
      widget.onUnpaired?.call();
      return;
    }
    // A whole sync is through (also offline: then the cache is all there
    // is) -- from now on an empty album really is empty.
    _syncedOnce = true;
    _apply(result);
    unawaited(widget.heartbeatService.submitHeartbeat(fcmToken: _fcmToken));
  }

  bool _syncedOnce = false;

  /// The server's first answer, before the rest of the sync (SyncService.
  /// onEarlyResult): settings and album switches take effect right away.
  void _applyEarly(SyncResult early) {
    debugPrint('SmileFrameTiming: settings applied (early) captions=${early.settings?.showCaptions} interval=${early.settings?.slideshowIntervalSeconds}');
    if (mounted) _apply(early, early: true);
  }

  /// Only the settings, straight from a push -- photos and albums come with
  /// the sync that follows (2026-10-27).
  void _applySettings(FrameSettingsInfo settings) {
    if (!mounted || !_loadedOnce) return;
    // The code changed or was taken away: locked again.
    if (_unlocked && settings.unlockCodeHash != _settings?.unlockCodeHash) _lock();
    debugPrint('SmileFrameTiming: settings applied (push) captions=${settings.showCaptions} interval=${settings.slideshowIntervalSeconds}');
    FrameLanguage.apply(settings.language);
    setState(() {
      if (_choiceChanged(_settings, settings)) _startOver();
      _settings = settings;
      _rebuildPlaylist();
    });
    _updateQuiet();
    _updateRotation();
    _restartAdvanceTimer();
  }

  /// Arrived during a sync that is still running (each download shows at
  /// once): noticed together when it is through -- one chime and one hint,
  /// not one per photo (2026-11-24).
  final List<CachedMediaEntry> _heldArrived = [];

  void _apply(SyncResult result, {bool early = false}) {
    final all = result.allEntries.isNotEmpty ? result.allEntries : result.entries;
    final known = _knownIds;
    // The sync right after the first fill still counts as filling: the
    // first result may have held only the album shown, and the other
    // albums' photos must not come as "N neue Fotos" (testsuite ch13,
    // 2026-11-27).
    var arrived = known == null || result.firstFill || _justFilled
        ? const <CachedMediaEntry>[]
        : all.where((e) => !known.contains(e.mediaItemId)).toList();
    if (result.firstFill) {
      _justFilled = true;
    } else if (!early) {
      _justFilled = false;
    }
    if (early) {
      _heldArrived.addAll(arrived);
      arrived = const [];
    } else if (_heldArrived.isNotEmpty) {
      final present = {for (final e in all) e.mediaItemId};
      arrived = [..._heldArrived.where((e) => present.contains(e.mediaItemId)), ...arrived];
      _heldArrived.clear();
    }
    // Only the albums known after the last complete sync count: an album
    // downloads in several early results, and its later photos must not
    // count as new just because its first ones already arrived.
    if (!early) {
      final knownChannels = _knownChannels;
      if (knownChannels != null) {
        arrived = arrived.where((e) => e.channelId == null || knownChannels.contains(e.channelId)).toList();
      }
      _knownChannels = {
        ...?knownChannels,
        for (final c in result.assignedChannels) c.channelId,
        for (final e in all)
          if (e.channelId != null) e.channelId!,
      };
    }
    // Another album (from the app or the Frame): it shows from its first
    // photo, and a running "Neueste" round ends (2026-10-14: the round kept
    // going and hid the switch).
    final albumChanged = _currentChannelId != null && result.channelId != null && result.channelId != _currentChannelId;
    // The unlock code changed or was taken away: locked again.
    if (_unlocked && result.settings?.unlockCodeHash != _settings?.unlockCodeHash) _lock();
    if (result.settings != null) FrameLanguage.apply(result.settings!.language);
    setState(() {
      if (albumChanged || _choiceChanged(_settings, result.settings)) _startOver();
      _deactivated = result.deactivated;
      _offlineExpired = result.offlineExpired;
      _offlineRetryTimer?.cancel();
      if (result.offline) _offlineRetryTimer = Timer(_offlineRetryInterval, _sync);
      _albumEntries = result.entries;
      _allEntries = all;
      _settings = result.settings;
      _loadedOnce = true;
      _currentChannelId = result.channelId;
      _assignedChannels = result.assignedChannels;
      if (result.favorites != null) _favorites = result.favorites!;
      _rebuildPlaylist();
    });
    _knownIds = {...?known, for (final e in all) e.mediaItemId};
    _noticeArrived(arrived);
    _updateQuiet();
    _updateRotation();
    _showArrived(arrived);
    final pending = _pendingShowId;
    if (pending != null) _showMedia(pending, retry: false);
    _restartAdvanceTimer();
  }

  /// "Was läuft" (or its order or count) chosen anew in the app: the new
  /// choice wins at once (Ernst 2026-10-27: it kept the photo on screen,
  /// or a running "Neueste"/Lieblingsbilder round, and seemed not to react).
  static bool _choiceChanged(FrameSettingsInfo? before, FrameSettingsInfo? now) =>
      before != null &&
      now != null &&
      (before.contentMode != now.contentMode || before.playOrder != now.playOrder || before.recentCount != now.recentCount);

  /// From the first photo of what is to be shown, any round ended.
  void _startOver() {
    _newestRound = false;
    _favoritesRound = false;
    _spotlight = null;
    _showGrid = false;
    _playlist = [];
    _currentIndex = 0;
    _slideNumber++;
  }

  // --- The playlist -----------------------------------------------------

  /// The settings' content and order -- keeping the photo on screen where
  /// it is when it is still part of it.
  void _rebuildPlaylist() {
    final keepId = _playlist.isEmpty ? null : _playlist[_currentIndex % _playlist.length].mediaItemId;
    final settings = _settings;
    final mode = _favoritesRound ? 'favorites' : (_newestRound ? 'recent' : settings?.contentMode ?? 'album');
    final order = _newestRound ? 'newest' : settings?.playOrder ?? 'oldest';
    List<CachedMediaEntry> ordered(List<CachedMediaEntry> list) {
      final copy = [...list];
      switch (order) {
        case 'newest':
          copy.sort((a, b) => b.sortOrder.compareTo(a.sortOrder));
        case 'shuffle':
          copy
            ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder))
            ..shuffle(Random(_shuffleSeed));
        default:
          copy.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      }
      return copy;
    }

    final all = {for (final e in _allEntries) e.mediaItemId: e}.values.toList();
    switch (mode) {
      case 'recent':
        final count = _newestRound ? (_newestCount ?? 20) : settings?.recentCount ?? 20;
        final newest = ([...all]..sort((a, b) => b.sortOrder.compareTo(a.sortOrder))).take(count).toList();
        _playlist = ordered(newest);
      case 'favorites':
        final ids = _favoriteIds;
        final favorites = all.where((e) => ids.contains(e.mediaItemId)).toList();
        if (_favoritesRound) {
          // The round: newest marked first.
          final rank = {for (final (i, id) in _orderedFavoriteIds.indexed) id: i};
          _playlist = favorites..sort((a, b) => (rank[a.mediaItemId] ?? 0).compareTo(rank[b.mediaItemId] ?? 0));
        } else {
          _playlist = ordered(favorites);
        }
        if (_playlist.isEmpty) {
          if (_favoritesRound) {
            // All taken back (also from the app): the round is over
            // (2026-10-14: it went on with the album, button still "on").
            _favoritesRound = false;
            _rebuildPlaylist();
            return;
          }
          // None (yet) on this Frame: its album instead of a black screen.
          _playlist = ordered(_albumEntries);
        }
      case 'rotate':
        final albums = [..._assignedChannels]..sort((a, b) => (a.sortOrder ?? 0).compareTo(b.sortOrder ?? 0));
        // "Zufällig" mixes all albums together (Ernst 2026-11-26: Rodeln
        // and Enkelkinder should come mixed); otherwise album after album.
        _playlist = order == 'shuffle'
            ? ordered([
                for (final album in albums) ...all.where((e) => e.channelId == album.channelId),
              ])
            : [
                for (final album in albums) ...ordered(all.where((e) => e.channelId == album.channelId).toList()),
              ];
        if (_playlist.isEmpty) _playlist = ordered(_albumEntries);
      default:
        _playlist = ordered(_albumEntries);
    }
    // "Heute vor einem Jahr" (2026-11-09, migrations/0100): what was taken
    // on this day in earlier years comes back as every 10th picture, the
    // day's ones taking turns (2026-11-25: once per round at the start went
    // unnoticed) -- not in the rounds.
    if ((settings?.onThisDay ?? true) && !_newestRound && !_favoritesRound) {
      final today = _playlist.where(_isOnThisDay).toList();
      final rest = _playlist.where((e) => !_isOnThisDay(e)).toList();
      if (today.isNotEmpty && rest.isNotEmpty) {
        var turn = 0;
        _playlist = [
          for (final (i, e) in rest.indexed) ...[
            if (i % (_onThisDayEvery - 1) == 0) today[turn++ % today.length],
            e,
          ],
        ];
      }
    }
    // "Keine Videos" (2026-10-18, migrations/0085): photos only.
    if (settings?.videoLength == 'none') _playlist = _playlist.where((e) => !e.isVideo).toList();
    final keep = keepId == null ? -1 : _playlist.indexWhere((e) => e.mediaItemId == keepId);
    _currentIndex = keep >= 0 ? keep : (_currentIndex < _playlist.length ? _currentIndex : 0);
  }

  /// One of "Heute vor einem Jahr" among this many pictures.
  static const _onThisDayEvery = 10;

  /// Taken on this day (month and day) in an earlier year.
  static bool _isOnThisDay(CachedMediaEntry e) {
    final taken = e.takenOrSent;
    final now = DateTime.now();
    return taken.month == now.month && taken.day == now.day && taken.year < now.year;
  }

  /// Lieblingsbilder as shown: the server's, with marks not yet sent.
  List<String> get _orderedFavoriteIds {
    final pending = widget.syncService.pendingFavorites;
    return [
      for (final e in pending.entries)
        if (e.value) e.key,
      for (final id in _favorites)
        if (!pending.containsKey(id)) id,
    ];
  }

  Set<String> get _favoriteIds => _orderedFavoriteIds.toSet();

  /// Lieblingsbilder this Frame has cached -- the button only shows then.
  bool get _hasFavorites {
    final ids = _favoriteIds;
    return _allEntries.any((e) => ids.contains(e.mediaItemId));
  }

  /// "Merken": a big heart and "Gemerkt" (or "Nicht mehr gemerkt"), then it
  /// goes to the server with the next sync, which starts right away.
  /// The photo on screen, or [entry] (a heart in the overview).
  void _toggleFavorite([CachedMediaEntry? entry]) {
    final current = entry ?? _current;
    if (current == null) return;
    final on = !_favoriteIds.contains(current.mediaItemId);
    widget.syncService.markFavorite(current.mediaItemId, on);
    setState(() => _heartFlash = on);
    _hideHeart?.cancel();
    _hideHeart = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _heartFlash = null);
    });
    unawaited(_sync());
  }

  /// "Neueste" or "Lieblingsbilder" tapped again: back to what is set.
  void _endRound() {
    setState(() {
      _newestRound = false;
      _favoritesRound = false;
      _spotlight = null;
      _rebuildPlaylist();
      _slideNumber++;
    });
    _restartAdvanceTimer();
  }

  /// The overview always shows the whole album (or what plays, when that is
  /// all albums in turn or the newest) -- not just the Lieblingsbilder, so
  /// more can be marked there (2026-10-14).
  List<CachedMediaEntry> get _overviewItems {
    // Lieblingsbilder playing: the overview shows exactly those (2026-10-17).
    final favoritesOnly = _favoritesRound || (_settings?.contentMode == 'favorites');
    // Each once: "Heute vor einem Jahr" comes up several times in what plays.
    final playing = {for (final e in _playlist) e.mediaItemId: e}.values.toList();
    if (favoritesOnly && playing.isNotEmpty) return playing;
    if (!_newestRound) return playing;
    final album = [
      for (final e in _albumEntries)
        if (_settings?.videoLength != 'none' || !e.isVideo) e,
    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return album.isEmpty ? playing : album;
  }

  void _playFavorites() {
    setState(() {
      _favoritesRound = true;
      _newestRound = false;
      _showGrid = false;
      _spotlight = null;
      _rebuildPlaylist();
      _currentIndex = 0;
      _slideNumber++;
    });
    _restartAdvanceTimer();
  }

  CachedMediaEntry? get _current =>
      _spotlight ?? (_playlist.isEmpty ? null : _playlist[_currentIndex % _playlist.length]);

  bool get _showingVideo => _current?.isVideo ?? false;

  /// Ton an/aus on the Frame itself (2026-10-17): only for the video playing
  /// right now (this slide); the next one follows the app's setting again.
  /// Never saved, never sent to the server.
  int? _soundForSlide;
  bool _soundOverride = false;

  bool get _videoWithSound =>
      _soundForSlide == _slideNumber ? _soundOverride : (_settings?.videoSound ?? true);

  /// Ton for all videos from the Frame (2026-11-19, controls.sound_all):
  /// a tap on the sound button asks "only this video / all videos"; no
  /// answer within 8 seconds counts as "only this video".
  bool _soundChoice = false;
  Timer? _soundChoiceTimer;
  String? _soundNote;
  Timer? _soundNoteTimer;

  void _toggleSound() {
    if (!_controls.soundAll) {
      _setSound(all: false);
      return;
    }
    _hideBar?.cancel();
    _soundChoiceTimer?.cancel();
    final slide = _slideNumber;
    setState(() => _soundChoice = true);
    _soundChoiceTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted || !_soundChoice) return;
      if (_slideNumber == slide && _showingVideo) {
        _setSound(all: false);
      } else {
        setState(() => _soundChoice = false);
      }
    });
  }

  void _setSound({required bool all}) {
    final t = SmileTexts.of(context);
    final on = !_videoWithSound;
    _soundChoiceTimer?.cancel();
    setState(() {
      _soundChoice = false;
      _soundOverride = on;
      _soundForSlide = _slideNumber;
      _soundNote = all ? (on ? t.soundAllOn : t.soundAllOff) : (on ? t.soundOneOn : t.soundOneOff);
    });
    if (all) _changeSettings({'video_sound': on});
    _soundNoteTimer?.cancel();
    _soundNoteTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _soundNote = null);
    });
    _keepBar();
  }

  FrameControls get _controls => _unlocked ? FrameControls.all : (_settings?.effectiveControls ?? const FrameControls());

  // --- Kindersperre (migrations/0089) -----------------------------------
  // A long press on the clock (or its corner) and the code: every button,
  // until 2 minutes without a touch or "Sperren".

  bool _unlocked = false;
  Timer? _relock;
  int _wrongCodes = 0;
  DateTime? _codeBlockedUntil;
  // 60 s after the last touch, counting down visibly (Ernst 2026-11-04:
  // a mother who forgets "Sperren" must not leave it open).
  static const _relockAfter = Duration(minutes: 2); // Ernst 2026-11-05: 2 instead of 1
  DateTime? _relockAt;
  Timer? _countdown;

  Future<void> _askUnlock() async {
    final hash = _settings?.unlockCodeHash;
    if (hash == null || _unlocked) return;
    final t = SmileTexts.of(context);
    final blocked = _codeBlockedUntil;
    if (blocked != null && DateTime.now().isBefore(blocked)) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(t.unlockWaitMinute, style: const TextStyle(fontSize: 22)),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.actionConfirm))],
        ),
      );
      return;
    }
    final frameId = await widget.syncService.frameId;
    if (frameId == null || !mounted) return;
    String hashOf(String code) => sha256.convert(utf8.encode('$frameId:$code')).toString();
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black87,
      builder: (context) => _UnlockPad(
        check: (code) {
          if (hashOf(code) == hash) return true;
          _wrongCodes++;
          return false;
        },
        tooMany: () => _wrongCodes >= 3,
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      _wrongCodes = 0;
      widget.syncService.unlockProof = hash;
      setState(() {
        _unlocked = true;
        _barVisible = true;
      });
      _touchedWhileUnlocked();
      _keepBar();
    } else if (_wrongCodes >= 3) {
      _wrongCodes = 0;
      _codeBlockedUntil = DateTime.now().add(const Duration(minutes: 1));
    }
  }

  void _touchedWhileUnlocked() {
    if (!_unlocked) return;
    _relock?.cancel();
    _relock = Timer(_relockAfter, _lock);
    _relockAt = DateTime.now().add(_relockAfter);
    _countdown ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _unlocked) setState(() {});
    });
    if (mounted) setState(() {});
  }

  void _lock() {
    _relock?.cancel();
    _countdown?.cancel();
    _countdown = null;
    _relockAt = null;
    widget.syncService.unlockProof = null;
    if (!mounted || !_unlocked) return;
    setState(() => _unlocked = false);
  }

  /// What it last told the server it plays (a round or none).
  String? _reportedRound = 'unknown';

  /// Called with every change of what plays (through _restartAdvanceTimer):
  /// a round started or ended goes to the server for the app (0077).
  void _reportRound() {
    final round = _favoritesRound ? 'favorites' : (_newestRound ? 'newest' : null);
    if (round == _reportedRound) return;
    _reportedRound = round;
    widget.syncService.reportRound(round);
    unawaited(_sync());
  }

  void _restartAdvanceTimer() {
    _reportRound();
    _advanceTimer?.cancel();
    // A video plays to its end and moves on by itself (VideoSlide); the
    // timer only paces photos. Paused, quiet or in the overview: nothing.
    // A video plays to its end -- unless it may only last as long as a
    // photo (0079).
    final videoAsPhoto = _settings?.videoLength == 'photo';
    if ((_showingVideo && !videoAsPhoto) || _paused || _quiet || _showGrid || _zoomHeld) return;
    if (_settings?.displayMode == 'manual') return;
    // "Neueste" ends even with a single photo; "Lieblingsbilder" with one
    // photo just stays on it (endless, 2026-10-14).
    if (_playlist.length < 2 &&
        _spotlight == null &&
        _settings?.endBehavior != 'overview' &&
        !_newestRound) {
      return;
    }
    final seconds = _settings?.slideshowIntervalSeconds ?? 10;
    // Never cut a video short (2026-10-09): a video reached any other way
    // than by this timer -- from the overview, after an album switch --
    // used to be skipped after at most one interval.
    _advanceTimer = Timer(Duration(seconds: seconds), () {
      if (!_showingVideo || videoAsPhoto) _advance(1, automatic: true);
    });
  }

  // Bumped on every move, so even a single-video channel restarts its
  // video (same index, new slide) instead of freezing on the last frame.
  int _slideNumber = 0;

  void _advance(int delta, {bool automatic = false}) {
    if (_playlist.isEmpty) return;
    final fromSpotlight = _spotlight != null;
    final next = fromSpotlight && delta > 0 ? _currentIndex : _currentIndex + delta;
    final wrapped = automatic && next >= _playlist.length;
    setState(() {
      _spotlight = null;
      if (wrapped) {
        // The end of a round. "Lieblingsbilder" goes on endlessly until it
        // is tapped again or an album is picked (2026-10-14); "Neueste"
        // plays once.
        if (_favoritesRound) {
          _currentIndex = 0;
        } else if (_newestRound) {
          _newestRound = false;
          _rebuildPlaylist();
          _currentIndex = 0;
        } else if (_settings?.endBehavior == 'overview') {
          _currentIndex = 0;
          _openGrid();
        } else {
          if (_settings?.playOrder == 'shuffle') {
            _shuffleSeed++;
            _rebuildPlaylist();
          }
          _currentIndex = 0;
        }
      } else {
        _currentIndex = next % _playlist.length;
        if (_currentIndex < 0) _currentIndex += _playlist.length;
      }
      _slideNumber++;
    });
    _restartAdvanceTimer();
  }

  void _onVideoFinished() {
    if (_settings?.displayMode == 'manual' || _paused) return; // stays until moved on
    _advance(1, automatic: true);
  }

  // --- New photos and the remote control ----------------------------------

  /// Just arrived: the newest of them at once, with "Neu von …" (if set).
  void _showArrived(List<CachedMediaEntry> arrived) {
    if (arrived.isEmpty || _quiet || !(_settings?.showNewImmediately ?? true)) return;
    final inPlaylist = arrived.where((e) => _playlist.any((p) => p.mediaItemId == e.mediaItemId)).toList()
      ..sort((a, b) => b.sortOrder.compareTo(a.sortOrder));
    if (inPlaylist.isEmpty) return;
    final newest = inPlaylist.first;
    setState(() {
      _showGrid = false;
      _spotlight = null;
      _currentIndex = _playlist.indexWhere((e) => e.mediaItemId == newest.mediaItemId);
      _slideNumber++;
      _newFrom = newest.senderName;
    });
    _hideNewFrom?.cancel();
    if (_newFrom != null) {
      _hideNewFrom = Timer(const Duration(seconds: 12), () {
        if (mounted) setState(() => _newFrom = null);
      });
    }
    _restartAdvanceTimer();
  }

  void _onCommand(String command, Map<String, dynamic> data) {
    if (!mounted) return;
    switch (command) {
      case 'pause':
        _setPaused(true);
      case 'play':
        _setPaused(false);
      case 'next':
        _advance(1);
      case 'back':
        _advance(-1);
      case 'newest':
        _playNewest();
      // "Neueste beenden" in the app's remote (Ernst 2026-11-30).
      case 'round_end':
        if (_newestRound || _favoritesRound) _endRound();
      case 'show':
        final id = data['media_item_id'];
        if (id is String) _showMedia(id, retry: true);
    }
  }

  void _setPaused(bool paused) {
    _easyResume?.cancel();
    setState(() {
      _paused = paused;
      if (!paused) _easyStopped = false;
    });
    // Stopped by a tap: on by itself after 10 minutes, so the Frame never
    // stays on one picture for days.
    if (paused && _easyStopped) _easyResume = Timer(const Duration(minutes: 10), () => _setPaused(false));
    _restartAdvanceTimer();
  }

  /// Stopped with Easy Stopping (not with the Pause button or the remote).
  bool _easyStopped = false;
  Timer? _easyResume;

  /// The short note in the middle (Ernst 2026-10-28: only briefly, then a
  /// small stop sign bottom right): true = stopped, false = goes on.
  bool? _easyFlash;
  Timer? _easyFlashTimer;

  /// What the middle note said last -- kept while it fades out.
  bool _lastFlash = true;

  void _flashEasy({required bool stopped}) {
    _easyFlashTimer?.cancel();
    _lastFlash = stopped;
    setState(() => _easyFlash = stopped);
    _easyFlashTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _easyFlash = null);
    });
  }

  /// While stopped: a small sign bottom right.
  Widget _easyStoppedSign(SmileTexts t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(30)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(SmileIcons.pause, color: Colors.white, size: 26),
            const SizedBox(width: 8),
            Text(t.easyStoppedTitle, style: const TextStyle(color: Colors.white, fontSize: 18)),
          ],
        ),
      );

  Widget _easyStoppedHint(SmileTexts t, {required bool stopped}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
        decoration: BoxDecoration(color: const Color(0xD20F0F0F), borderRadius: BorderRadius.circular(28)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(stopped ? SmileIcons.pause : SmileIcons.playFilled, color: Colors.white, size: 48),
            const SizedBox(height: 8),
            Text(
              stopped ? t.easyStoppedTitle : t.easyResumedTitle,
              style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w600),
            ),
            if (stopped) ...[
              const SizedBox(height: 4),
              Text(t.easyStoppedHint, style: const TextStyle(color: Colors.white70, fontSize: 18)),
              if (_controls.any) ...[
                const SizedBox(height: 2),
                Text(t.easyLongPressHint, style: const TextStyle(color: Colors.white54, fontSize: 16)),
              ],
            ],
          ],
        ),
      );

  // --- Noticing new photos (migrations/0093) -----------------------------

  /// Arrived and not looked at yet: the hint stays until someone taps.
  List<CachedMediaEntry> _unseen = const [];
  Timer? _remind;
  int _reminded = 0;

  void _noticeArrived(List<CachedMediaEntry> arrived) {
    final s = _settings;
    if (arrived.isEmpty || s == null) return;
    if (s.newSound && !_quiet) FrameChime.play();
    if (s.newHint) setState(() => _unseen = [..._unseen, ...arrived]);
    _remind?.cancel();
    _reminded = 0;
    if (s.newSound && s.newSoundReminder) {
      _remind = Timer.periodic(const Duration(hours: 1), (timer) {
        final now = _settings;
        if (_reminded >= 3 || now == null || !now.newSound || !now.newSoundReminder) {
          timer.cancel();
          return;
        }
        // Only while nobody has looked yet: the hint is still there.
        if (_unseen.isEmpty) {
          timer.cancel();
          return;
        }
        if (_quiet) return;
        _reminded++;
        FrameChime.play();
      });
    }
  }

  /// A tap while something new waits: those, newest first, then as before.
  void _showUnseen() {
    final count = _unseen.length;
    _remind?.cancel();
    setState(() {
      _unseen = const [];
      _newFrom = null;
    });
    _playNewest(count: count);
  }

  String _unseenText(SmileTexts t) {
    final items = _unseen;
    final videos = items.where((e) => e.isVideo).length;
    final what = items.length == 1
        ? (videos == 1 ? t.newOneVideo : t.newOnePhoto)
        : videos == 0
            ? t.newManyPhotos(items.length)
            : videos == items.length
                ? t.newManyVideos(items.length)
                : t.newManyMixed(items.length);
    final names = <String>[];
    for (final e in items) {
      final n = e.senderName;
      if (n != null && n.isNotEmpty && !names.contains(n)) names.add(n);
    }
    if (names.isEmpty) return what;
    final who = names.length == 1
        ? names.first
        : t.namesAnd(names.sublist(0, names.length - 1).join(', '), names.last);
    return '$what ${t.newFromNames(who)}';
  }

  Widget _unseenHint(SmileTexts t) {
    final first = _unseen.firstWhere((e) => e.senderName != null, orElse: () => _unseen.first);
    return _GlowingHint(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SmileAvatar(name: first.senderName ?? '', size: 44),
          const SizedBox(width: 14),
          Flexible(
            child: Text(
              _unseenText(t),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 16),
          Text(t.newTapToSee, style: const TextStyle(color: SmileTheme.primary, fontSize: 22, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  void _playNewest({int? count}) {
    _newestCount = count;
    setState(() {
      _newestRound = true;
      _favoritesRound = false;
      _showGrid = false;
      _spotlight = null;
      _rebuildPlaylist();
      _currentIndex = 0;
      _slideNumber++;
    });
    _restartAdvanceTimer();
  }

  /// "Jetzt am Frame zeigen" from the app: at once if it is cached, else
  /// right after the next sync has fetched it.
  void _showMedia(String mediaItemId, {required bool retry}) {
    final index = _playlist.indexWhere((e) => e.mediaItemId == mediaItemId);
    CachedMediaEntry? found;
    for (final e in _allEntries) {
      if (e.mediaItemId == mediaItemId) found = e;
    }
    if (index < 0 && found == null) {
      _pendingShowId = retry ? mediaItemId : null;
      if (retry) unawaited(_sync());
      return;
    }
    _pendingShowId = null;
    setState(() {
      _showGrid = false;
      if (index >= 0) {
        _spotlight = null;
        _currentIndex = index;
      } else {
        _spotlight = found;
      }
      _slideNumber++;
    });
    _restartAdvanceTimer();
  }

  // --- Clock and Nachtruhe ------------------------------------------------

  void _tickClock() {
    if (!mounted) return;
    final wasQuiet = _quiet;
    _updateQuiet();
    if ((_settings?.showClock ?? false) || wasQuiet != _quiet) setState(() => _now = DateTime.now());
  }

  static int? _minutesOf(String? time) {
    if (time == null) return null;
    final parts = time.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    return h == null || m == null ? null : h * 60 + m;
  }

  void _updateQuiet() {
    final from = _minutesOf(_settings?.quietFrom);
    final to = _minutesOf(_settings?.quietTo);
    final now = DateTime.now();
    final minute = now.hour * 60 + now.minute;
    final quiet = from != null && to != null && from != to &&
        (from < to ? minute >= from && minute < to : minute >= from || minute < to);
    if (quiet == _quiet) return;
    setState(() {
      _quiet = quiet;
      _barVisible = false;
      _slideNumber++;
    });
    unawaited(_window.invokeMethod<void>('setDim', quiet).catchError((Object _) {}));
    _restartAdvanceTimer();
  }

  // --- Big buttons --------------------------------------------------------

  void _onTap() {
    // Something new waits: a tap shows it -- on every level, also "Nur
    // zuschauen" (2026-10-28).
    if (_unseen.isNotEmpty && !_quiet) {
      _showUnseen();
      return;
    }
    // Easy Stopping (2026-10-28): a tap stops, the next goes on -- on every
    // level; with buttons they show along with it.
    if ((_settings?.easyStop ?? true) && !_quiet && !_showGrid) {
      if (_paused) {
        setState(() => _barVisible = false);
        _setPaused(false);
        _flashEasy(stopped: false);
      } else {
        // Only stopping -- the buttons come with a long press (Ernst
        // 2026-10-30: both at once was confusing).
        _easyStopped = true;
        _setPaused(true);
        _flashEasy(stopped: true);
      }
      return;
    }
    if (!_controls.any || _quiet) return;
    setState(() => _barVisible = !_barVisible);
    _keepBar();
  }

  void _onLongPress() {
    if (!_controls.any || _quiet) return;
    setState(() => _barVisible = true);
    _keepBar();
  }

  /// The quiet trace of a wipe (2026-11-18), also where swiping does nothing.
  final _dust = GlobalKey<SwipeDustState>();

  void _onSwipeStart(DragStartDetails details) {
    if (!_quiet) _dust.currentState?.start(details.localPosition);
  }

  void _onSwipeUpdate(DragUpdateDetails details) {
    if (!_quiet) _dust.currentState?.moveTo(details.localPosition);
  }

  void _onSwipe(DragEndDetails details) {
    _dust.currentState?.end();
    if (_quiet) return;
    final v = details.primaryVelocity ?? 0;
    if (v < -300 && _controls.next) {
      _advance(1);
    } else if (v > 300 && _controls.back) {
      _advance(-1);
    }
  }

  void _keepBar() {
    _hideBar?.cancel();
    if (_barVisible) {
      _hideBar = Timer(const Duration(seconds: 8), () {
        if (mounted) setState(() => _barVisible = false);
      });
    }
  }

  void _openGrid() {
    _showGrid = true;
    _barVisible = false;
    _armGridTimeout();
  }

  /// Nobody touches the overview for 2 minutes: back to the slideshow (so a
  /// Frame on a low level never stays there).
  void _armGridTimeout() {
    _gridTimeout?.cancel();
    _gridTimeout = Timer(const Duration(minutes: 2), () {
      if (mounted && _showGrid) _closeGrid();
    });
  }

  void _closeGrid() {
    setState(() {
      _showGrid = false;
      _slideNumber++;
    });
    _gridTimeout?.cancel();
    _restartAdvanceTimer();
  }

  void _openInSlideshow(CachedMediaEntry entry) {
    setState(() {
      final index = _playlist.indexWhere((e) => e.mediaItemId == entry.mediaItemId);
      // Not in what plays right now (the overview shows the whole album):
      // shown once, then it goes on as before.
      _spotlight = index >= 0 ? null : entry;
      if (index >= 0) _currentIndex = index;
      _showGrid = false;
      _slideNumber++;
    });
    _gridTimeout?.cancel();
    _restartAdvanceTimer();
  }

  // Works offline too: every album is in the cache (2026-10-09).
  // Also while all albums play in turn or the newest: picking one shows
  // just that album (the server switches to "Ein Album", 2026-10-14).
  bool get _canSwitchAlbum => _controls.album && _assignedChannels.length > 1;

  Future<void> _pickChannel() async {
    _hideBar?.cancel();
    final sorted = [..._assignedChannels]..sort((a, b) => (a.sortOrder ?? 0).compareTo(b.sortOrder ?? 0));
    final picked = await showModalBottomSheet<String>(
      context: context,
      // Scrolls when there are more albums than fit (found 2026-10-10 with
      // 7 albums on the landscape P610: "bottom overflowed").
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1C1E22),
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85, maxWidth: MediaQuery.sizeOf(context).width * 0.96),
      builder: (context) => _FrameSheet(
        title: SmileTexts.of(context).chooseAlbum,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final channel in sorted)
                    ListTile(
                      minTileHeight: 72,
                      leading: const SmileObjectIcon(icon: SmileIcons.album, size: 48),
                      title: Text(channel.name ?? channel.channelId, style: const TextStyle(fontSize: 22)),
                      trailing: channel.channelId == _currentChannelId
                          ? const Icon(SmileIcons.accept, color: SmileTheme.primary, size: 32)
                          : null,
                      onTap: () => Navigator.of(context).pop(channel.channelId),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    _keepBar();
    final showsJustThat = (_settings?.contentMode ?? 'album') == 'album' && !_newestRound && !_favoritesRound;
    if (picked == null || (picked == _currentChannelId && showsJustThat)) return;
    setState(() {
      _newestRound = false;
      _favoritesRound = false;
    });
    await widget.syncService.selectChannel(picked);
    await _sync();
  }

  /// A setting changed on the Frame itself: sent with the next sync, which
  /// starts right away (the server only takes what the controls allow).
  void _changeSettings(Map<String, Object?> settings) {
    widget.syncService.changeSettings(settings);
    unawaited(_sync());
  }

  Future<void> _pickDuration() async {
    _hideBar?.cancel();
    final t = SmileTexts.of(context);
    final current = _settings?.slideshowIntervalSeconds ?? 10;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF1C1E22),
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.96),
      builder: (context) => _FrameSheet(
        title: t.durationQuestion,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ChoiceBar(parts: [
                for (final seconds in const [5, 10, 20, 60])
                  (
                    seconds == 60 ? t.oneMinute : t.secondsValue(seconds),
                    seconds == current,
                    () => Navigator.of(context).pop(seconds),
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
    _keepBar();
    if (picked != null && picked != current) _changeSettings({'slideshow_interval_seconds': picked});
  }

  Future<void> _openPlayback() async {
    _hideBar?.cancel();
    final t = SmileTexts.of(context);
    final s = _settings;
    var content = s?.contentMode ?? 'album';
    var order = s?.playOrder ?? 'oldest';
    var end = s?.endBehavior ?? 'loop';
    var sound = s?.videoSound ?? true;
    var clock = s?.showClock ?? false;
    var sender = s?.showSender ?? true;
    var captions = s?.showCaptions ?? true;
    var videoLength = s?.videoLength ?? 'full';
    var fill = s?.fillMode ?? 'auto';
    var zoom = s?.slowZoom ?? true;
    var recent = s?.recentCount ?? 20;
    var showNew = s?.showNewImmediately ?? true;
    var rotate = s?.rotateWithDevice ?? false;
    // "22:00:00" -> "22:00"; null = no Nachtruhe.
    String? hhmm(String? v) => v == null || v.length < 5 ? null : v.substring(0, 5);
    var quietFrom = hhmm(s?.quietFrom);
    var quietTo = hhmm(s?.quietTo);
    final seconds = s?.slideshowIntervalSeconds ?? 10;
    // Design A "Leisten" (Ernst 2026-11-19): every question one bar, the
    // chosen part filled with a check; on/off settings are real switches in
    // their own column. Everything fits the width -- nothing scrolls sideways.
    final screen = MediaQuery.sizeOf(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1C1E22),
      constraints: BoxConstraints(maxHeight: screen.height * 0.92, maxWidth: screen.width * 0.96),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          void set(String key, Object value, VoidCallback local) {
            setSheet(local);
            _changeSettings({key: value});
          }

          Widget label(String text) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(text.toUpperCase(),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: Color(0xFF9AA1AA))),
              );

          Widget bar(String title, List<(String, bool, VoidCallback)> parts) => Padding(
                padding: const EdgeInsets.only(bottom: 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [label(title), _ChoiceBar(parts: parts)],
                ),
              );

          String hour(String v) => v.endsWith(':00') ? '${int.parse(v.substring(0, 2))}' : v;

          final choices = <Widget>[
            bar(t.whatPlays, [
              for (final (value, text) in [('album', t.contentAlbum), ('rotate', t.contentRotate), ('recent', t.contentRecent)])
                (text, content == value, () => set('content_mode', value, () => content = value)),
            ]),
            // 2026-10-17: only with "Aktuelles".
            if (content == 'recent')
              bar(t.recentCountLabel, [
                for (final n in {10, 20, 50, 100, recent}.toList()..sort())
                  ('$n', recent == n, () => set('recent_count', n, () => recent = n)),
              ]),
            bar(t.playOrder, [
              for (final (value, text) in [('newest', t.orderNewest), ('oldest', t.orderOldest), ('shuffle', t.orderShuffle)])
                (text, order == value, () => set('play_order', value, () => order = value)),
            ]),
            bar(t.atEnd, [
              for (final (value, text) in [('loop', t.endLoop), ('overview', t.endOverview)])
                (text, end == value, () => set('end_behavior', value, () => end = value)),
            ]),
            bar(t.quietTime, [
              (
                t.quietOff,
                quietFrom == null,
                () {
                  setSheet(() => quietFrom = quietTo = null);
                  _changeSettings({'quiet_from': null, 'quiet_to': null});
                },
              ),
              for (final (from, to) in {
                ('21:00', '07:00'),
                ('22:00', '07:00'),
                ('23:00', '07:00'),
                // A time set in the app shows as its own choice.
                if (quietFrom != null && quietTo != null) (quietFrom!, quietTo!),
              })
                (
                  t.quietPreset(hour(from), hour(to)),
                  quietFrom == from && quietTo == to,
                  () {
                    setSheet(() {
                      quietFrom = from;
                      quietTo = to;
                    });
                    _changeSettings({'quiet_from': from, 'quiet_to': to});
                  },
                ),
            ]),
            bar(t.videoLengthLabel, [
              for (final (value, text) in [('full', t.videoFull), ('photo', t.videoAsPhoto(seconds)), ('none', t.videoNone)])
                (text, videoLength == value, () => set('video_length', value, () => videoLength = value)),
            ]),
            bar(t.fillLabel, [
              for (final (value, text) in [('fit', t.fillNever), ('auto', t.fillAuto), ('fill', t.fillAlways)])
                (text, fill == value, () => set('fill_mode', value, () => fill = value)),
            ]),
          ];

          final switches = <Widget>[
            label(t.alsoLabel),
            _SwitchRow(icon: SmileIcons.soundOn, label: t.videoSound, value: sound, onTap: () => set('video_sound', !sound, () => sound = !sound)),
            _SwitchRow(icon: SmileIcons.timer, label: t.bigClock, value: clock, onTap: () => set('show_clock', !clock, () => clock = !clock)),
            _SwitchRow(icon: SmileIcons.picture, label: t.slowZoom, value: zoom, onTap: () => set('slow_zoom', !zoom, () => zoom = !zoom)),
            _SwitchRow(icon: SmileIcons.person, label: t.showSenderCaption, value: sender, onTap: () => set('show_sender', !sender, () => sender = !sender)),
            _SwitchRow(icon: SmileIcons.caption, label: t.showCaptions, value: captions, onTap: () => set('show_captions', !captions, () => captions = !captions)),
            _SwitchRow(icon: SmileIcons.newest, label: t.showNewNow, value: showNew, onTap: () => set('show_new_immediately', !showNew, () => showNew = !showNew)),
            _SwitchRow(icon: SmileIcons.rotate, label: t.rotateShort, value: rotate, onTap: () => set('rotate_with_device', !rotate, () => rotate = !rotate)),
          ];

          return _FrameSheet(
            title: t.playbackTitle,
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 900;
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(32, 0, 32, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: choices)),
                            const SizedBox(width: 40),
                            Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: switches)),
                          ],
                        )
                      else ...[
                        ...choices,
                        ...switches,
                      ],
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
    _keepBar();
  }

  // --- Build ----------------------------------------------------------------

  // --- Live look from the app (2026-11-18, migrations/0107) -----------------
  // Only the Space's Admin / Co-Admins; the Frame names who looks, the
  // whole time (Ernst: "zur Kontrolle, nicht zur Überwachung").
  final _liveShare = LiveShare();
  final _screenKey = GlobalKey();
  String? _liveWatcher;

  void _onLive(String watcher) {
    unawaited(_liveShare.run(
      watcher: watcher,
      capture: _captureScreen,
      state: _liveState,
      onWatcher: (name) {
        if (mounted && name != _liveWatcher) setState(() => _liveWatcher = name);
      },
    ));
  }

  final _overlayKey = GlobalKey();
  final _pillKey = GlobalKey();

  RenderRepaintBoundary? _boundary(GlobalKey key) {
    final o = key.currentContext?.findRenderObject();
    return o is RenderRepaintBoundary && o.hasSize ? o : null;
  }

  /// Exactly what the screen shows (with the "schaut mit" hint), about
  /// 640 pixels wide. A video's picture is missing from a Flutter
  /// screenshot (Ernst: no black video): its frame at the playing position
  /// is read from the file and laid in, the clock, title and hints over it.
  Future<Uint8List?> _captureScreen() async {
    final screen = _boundary(_screenKey);
    if (screen == null) return null;
    final ratio = min(1.0, 640 / screen.size.width);
    final full = await screen.toImage(pixelRatio: ratio);
    var result = full;
    try {
      final video = VideoSlide.onScreen;
      final overlay = _boundary(_overlayKey);
      final rect = video?.rect;
      if (video != null && rect != null && overlay != null && (_current?.isVideo ?? false) && !_showGrid && !_quiet) {
        final bytes = await _window.invokeMethod<Uint8List>('videoFrame', {
          'path': video.path,
          'ms': video.position.inMilliseconds,
          'width': (rect.width * ratio).round(),
        });
        if (bytes != null) {
          final picture = await decodeImageFromList(bytes);
          final over = await overlay.toImage(pixelRatio: ratio);
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final paint = Paint()..filterQuality = FilterQuality.medium;
          canvas.drawImage(full, Offset.zero, paint);
          canvas.drawImageRect(
            picture,
            Offset.zero & Size(picture.width.toDouble(), picture.height.toDouble()),
            Rect.fromLTWH(rect.left * ratio, rect.top * ratio, rect.width * ratio, rect.height * ratio),
            paint,
          );
          canvas.drawImage(over, overlay.localToGlobal(Offset.zero) * ratio, paint);
          // "… schaut mit" lies above both.
          final pill = _pillKey.currentContext?.findRenderObject();
          if (pill is RenderBox && pill.hasSize) {
            final r = pill.localToGlobal(Offset.zero) & pill.size;
            final src = Rect.fromLTRB(r.left * ratio, r.top * ratio, r.right * ratio, r.bottom * ratio);
            canvas.drawImageRect(full, src, src, paint);
          }
          result = await recorder.endRecording().toImage(full.width, full.height);
          picture.dispose();
          over.dispose();
        }
      }
      final data = await result.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      // A JPEG is about a tenth of the PNG: the picture arrives sooner.
      final png = data.buffer.asUint8List();
      try {
        return await _window.invokeMethod<Uint8List>('toJpeg', png) ?? png;
      } catch (_) {
        return png;
      }
    } finally {
      if (!identical(result, full)) result.dispose();
      full.dispose();
    }
  }

  Map<String, dynamic> _liveState() {
    final current = _current;
    return {
      'state': _quiet
          ? 'quiet'
          : _showGrid
              ? 'overview'
              : _paused
                  ? 'paused'
                  : 'playing',
      'album': ?_channelName(current?.channelId ?? _currentChannelId),
      'sender': ?current?.senderName,
      'video': current?.isVideo ?? false,
      // The live sound in the app (2026-11-19): which video, where, audible.
      ...?_liveVideo(current),
    };
  }

  Map<String, dynamic>? _liveVideo(CachedMediaEntry? current) {
    final video = VideoSlide.onScreen;
    if (current == null || !current.isVideo || video == null || _showGrid || _quiet) return null;
    return {
      'video_id': current.mediaItemId,
      'position_ms': video.position.inMilliseconds,
      'video_playing': video.playing,
      'sound': _videoWithSound && video.volume > 0.05,
    };
  }

  @override
  Widget build(BuildContext context) {
    final watcher = _liveWatcher;
    return RepaintBoundary(
      key: _screenKey,
      child: Stack(
        children: [
          Positioned.fill(child: _buildScreen(context)),
          // Smile too old for the server (migrations/0119, 2026-12-10): the
          // photos keep running, a small hint says why nothing new comes.
          ValueListenableBuilder<bool>(
            valueListenable: FrameUpdateHint.needed,
            builder: (context, needed, _) => !needed || _quiet
                ? const SizedBox.shrink()
                : Positioned(
                    left: 20,
                    bottom: 20,
                    child: IgnorePointer(
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(99),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                SmileTexts.of(context).frameUpdateNeeded,
                                style: const TextStyle(color: Colors.white, fontSize: 14),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          // At night the screen stays dark; otherwise always visible.
          if (watcher != null && !_quiet)
            Positioned(
              top: _unlocked ? 84 : 20,
              left: 0,
              right: 0,
              // Material: outside the Scaffold a Text gets the yellow
              // "no text style" underline.
              child: IgnorePointer(
                child: Material(
                  type: MaterialType.transparency,
                  child: Center(child: _watchingPill(SmileTexts.of(context), watcher)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _watchingPill(SmileTexts t, String name) => Container(
        key: _pillKey,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(30)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(SmileIcons.viewer, color: Colors.white, size: 22),
            const SizedBox(width: 8),
            Text(
              name.isEmpty ? t.frameLiveSomeone : t.frameLiveWatching(name),
              style: const TextStyle(color: Colors.white, fontSize: 18),
            ),
          ],
        ),
      );

  Widget _buildScreen(BuildContext context) {
    if (!_loadedOnce) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final t = SmileTexts.of(context);
    if (_offlineExpired || _deactivated) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              _offlineExpired ? t.frameOfflineTooLong : t.frameRevokedScreen,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 20),
            ),
          ),
        ),
      );
    }

    // Nachtruhe: dark, nothing plays (the display is dimmed as well).
    if (_quiet) return const Scaffold(backgroundColor: Colors.black, body: SizedBox.expand());

    final current = _current;
    final channelName = _channelName(current?.channelId ?? _currentChannelId);
    Widget body;
    if (current == null || _cacheDirPath == null) {
      // Which album is empty, and where to change it (2026-10-12) -- but
      // before the first sync is through, it is only still loading.
      body = !_syncedOnce
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 20),
                  Text(t.framePhotosLoading, style: const TextStyle(color: Colors.white70, fontSize: 20)),
                ],
              ),
            )
          : channelName == null
          ? SmileEmptyState(icon: SmileIcons.album, title: t.frameNoPhotos)
          : SmileEmptyState(icon: SmileIcons.album, title: t.frameAlbumEmpty(channelName), message: t.frameAlbumEmptyHint);
    } else if (_showGrid) {
      body = _buildGrid(t);
    } else {
      // A soft cross-fade between all slides (2026-10-12: every change was
      // a hard cut -- most noticeable when a video started over).
      body = AnimatedSwitcher(
        duration: const Duration(milliseconds: 600),
        child: SizedBox.expand(
          key: ValueKey(_slideNumber),
          child: current.isVideo
              ? VideoSlide(
                  key: ValueKey('${current.fileName}#$_slideNumber'),
                  entry: current,
                  cacheStore: widget.cacheStore,
                  onFinished: _onVideoFinished,
                  withSound: _videoWithSound,
                  paused: _paused,
                )
              : _stage(current),
        ),
      );
    }

    final settings = _settings;
    final caption = current?.caption?.trim();
    final String? title =
        // Hidden while the buttons show (Ernst 2026-11-05: it lay over them).
        !_showGrid && !_barVisible && (settings?.showCaptions ?? true) && caption != null && caption.isNotEmpty ? caption : null;
    // Pills at the bottom move up while a title is shown.
    final aboveTitle = title == null ? 0.0 : 110.0;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Listener(
        // Every touch while unlocked keeps it unlocked a while longer.
        onPointerDown: (_) {
          _touchedWhileUnlocked();
          if (_zoomHeld) _armZoomIdle();
        },
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Zoomed, a tap glides back to the whole photo.
        onTap: _showGrid ? null : (_zoomHeld ? _zoomOutNow : _onTap),
        // The buttons: a long press (with Easy Stopping a tap only stops).
        onLongPress: _showGrid || _zoomHeld ? null : _onLongPress,
        // Swiping like the big buttons (2026-10-17): left = Weiter (from
        // level 2), right = Zurück (from level 3) -- the same switches.
        onHorizontalDragStart: _showGrid || _zoomHeld ? null : _onSwipeStart,
        onHorizontalDragUpdate: _showGrid || _zoomHeld ? null : _onSwipeUpdate,
        onHorizontalDragEnd: _showGrid || _zoomHeld ? null : _onSwipe,
        child: Stack(
          children: [
            Positioned.fill(child: body),
            // Everything above the slide in its own layer: the live look
            // lays it over a video's picture (a screenshot has none).
            Positioned.fill(
              child: RepaintBoundary(
                key: _overlayKey,
                child: Stack(
                  children: [
            if (!_showGrid) Positioned.fill(child: SwipeDust(key: _dust)),
            // Top: only album · sender on the left and the clock on the
            // right -- fits also upright (2026-10-17). What round plays shows
            // on its button (coral border), no extra pill in the middle.
            if (!_showGrid && current != null && (settings?.showSender ?? true))
              Positioned(
                left: 20,
                top: 20,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width - 40 - ((settings?.showClock ?? false) ? 250 : 0),
                  ),
                  child: _caption(channelName, current.senderName),
                ),
              ),
            if (!_showGrid && (settings?.showClock ?? false)) Positioned(right: 20, top: 20, child: _clock()),
            // Kindersperre: a long press on the clock -- or where it would
            // be, when it is hidden -- asks for the code.
            if (settings?.unlockCodeHash != null && !_unlocked)
              Positioned(
                right: 0,
                top: 0,
                width: 300,
                height: 150,
                child: GestureDetector(behavior: HitTestBehavior.translucent, onLongPress: _askUnlock),
              ),
            if (_unlocked)
              Positioned(
                top: 20,
                left: 0,
                right: 0,
                child: Center(child: _unlockedPill(SmileTexts.of(context))),
              ),
            // "Neu von …" at the bottom, out of the way of clock and caption.
            // Something new waits for someone to look (migrations/0093).
            if (!_showGrid && _unseen.isNotEmpty && !_barVisible)
              Positioned(
                bottom: aboveTitle + 28,
                left: 24,
                right: 24,
                child: Center(child: _unseenHint(SmileTexts.of(context))),
              ),
            if (!_showGrid && _newFrom != null && _unseen.isEmpty && !_barVisible)
              Positioned(
                bottom: aboveTitle + (_paused ? 92 : 28),
                left: 0,
                right: 0,
                child: Center(child: _newFromPill(t.frameNewFrom(_newFrom!))),
              ),
            // "Heute vor einem Jahr · 2025" bottom left (2026-11-09).
            if (!_showGrid &&
                !_barVisible &&
                current != null &&
                (settings?.onThisDay ?? true) &&
                _isOnThisDay(current) &&
                _unseen.isEmpty &&
                _newFrom == null)
              Positioned(left: 24, bottom: aboveTitle + 24, child: IgnorePointer(child: _onThisDayPill(t, current))),
            if (_heartFlash != null) Positioned.fill(child: IgnorePointer(child: _heart(t, _heartFlash!))),
            // The rest of the buttons on the right edge (variant C, 2026-11-05),
            // fading and gliding in with the bottom ones.
            if (!_showGrid)
              Positioned(
                right: 20,
                top: 140,
                bottom: aboveTitle + 40,
                child: IgnorePointer(
                  ignoring: !_barVisible,
                  child: AnimatedOpacity(
                    opacity: _barVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeInOut,
                    child: AnimatedSlide(
                      offset: _barVisible ? Offset.zero : const Offset(0.15, 0),
                      duration: const Duration(milliseconds: 450),
                      curve: Curves.easeOut,
                      child: Center(child: SizedBox(width: 250, child: SingleChildScrollView(child: _rail(t)))),
                    ),
                  ),
                ),
              ),
            // Faded in and out, not switched (Ernst 2026-10-28).
            if (!_showGrid)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: _easyFlash == null ? 0 : 1,
                      duration: const Duration(milliseconds: 500),
                      curve: Curves.easeInOut,
                      child: AnimatedScale(
                        scale: _easyFlash == null ? 0.92 : 1,
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeOut,
                        child: _easyStoppedHint(t, stopped: _easyFlash ?? _lastFlash),
                      ),
                    ),
                  ),
                ),
              ),
            // While stopped: the sign pulses softly -- a still sign would
            // look as if the Frame had hung.
            if (!_showGrid && _paused && _easyStopped)
              Positioned(
                right: 24,
                bottom: aboveTitle + 24,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _easyFlash == null && !_barVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeInOut,
                    child: _easyStoppedSign(t),
                  ),
                ),
              ),
            if (!_showGrid && _paused && !_easyStopped && !_barVisible)
              Positioned(bottom: aboveTitle + 24, left: 0, right: 0, child: Center(child: _pausedPill(t))),
            // A video: the big sound button in the middle, with the bar.
            if (!_showGrid && _showingVideo && _soundChoice)
              Positioned.fill(child: Center(child: _soundChoiceCard(t)))
            else if (!_showGrid && _showingVideo && _barVisible)
              Positioned.fill(child: Center(child: _soundButton(t))),
            if (_soundNote != null && !_showGrid)
              Positioned(
                top: 110,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(30)),
                      child: Text(_soundNote!, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ),
            // At the bottom: the photo's title (2026-10-17, always while titles
            // are on) and, when open, the buttons below it.
            if (!_showGrid)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The title fades with its photo (Ernst 2026-11-10: it came
                    // without the photo's cross-fade).
                    AnimatedSize(
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.easeInOut,
                      alignment: Alignment.bottomCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 600),
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.bottomCenter,
                          children: [...previous, ?current],
                        ),
                        child: title == null
                            ? const SizedBox(key: ValueKey('notitle'), width: double.infinity)
                            : KeyedSubtree(key: ValueKey('title#$_slideNumber#$title'), child: _titleBand(title)),
                      ),
                    ),
                    // Fades and glides in and out (Ernst 2026-10-28: softer).
                    AnimatedSize(
                      duration: const Duration(milliseconds: 450),
                      curve: Curves.easeInOut,
                      alignment: Alignment.bottomCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 450),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(animation),
                            child: child,
                          ),
                        ),
                        child: _barVisible
                            ? KeyedSubtree(key: const ValueKey('bar'), child: _bar(t))
                            : const SizedBox(key: ValueKey('nobar'), width: double.infinity),
                      ),
                    ),
                  ],
                ),
              ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  String? _channelName(String? channelId) {
    for (final c in _assignedChannels) {
      if (c.channelId == channelId) return c.name;
    }
    return null;
  }

  Widget _caption(String? album, String? sender) {
    final text = [?album, ?sender].join('  ·  ');
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(14)),
      child: Text(text,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20)),
    );
  }

  /// Big and plain: time, weekday, date -- for someone who may not know
  /// which day it is.
  /// "1:47" until it locks again -- coral in the last 10 seconds.
  Widget _relockLeft() {
    final at = _relockAt;
    final left = at == null ? _relockAfter.inSeconds : at.difference(DateTime.now()).inSeconds.clamp(0, _relockAfter.inSeconds);
    final text = '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';
    return Text(
      text,
      style: TextStyle(
        color: left <= 10 ? SmileTheme.primary : Colors.white70,
        fontSize: 18,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _unlockedPill(SmileTexts t) => GestureDetector(
        onTap: _lock,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(30)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(SmileIcons.lockOpen, color: Colors.white, size: 22),
              const SizedBox(width: 8),
              Text(t.unlockedBadge, style: const TextStyle(color: Colors.white, fontSize: 18)),
              const SizedBox(width: 12),
              _relockLeft(),
              const SizedBox(width: 16),
              Text(t.lockNow, style: const TextStyle(color: SmileTheme.primary, fontSize: 18, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );

  Widget _clock() {
    final now = _now;
    final time = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            time,
            style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w600, height: 1.05,
                fontFeatures: [FontFeature.tabularFigures()]),
          ),
          Text(
            // "Dienstag, 10. November" in the Frame's language.
            DateFormat.MMMMEEEEd(Localizations.localeOf(context).toLanguageTag()).format(now),
            style: const TextStyle(color: Colors.white, fontSize: 18),
          ),
        ],
      ),
    );
  }

  /// "Ton aus … nur bei diesem Video / bei allen Videos" (2026-11-19).
  Widget _soundChoiceCard(SmileTexts t) {
    final on = _videoWithSound;
    Widget choice(String label, bool main, VoidCallback onTap) => SizedBox(
          width: double.infinity,
          child: Material(
            color: main ? SmileTheme.primary : const Color(0xFF2A2626),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 20),
                child: Text(label,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: main ? const Color(0xFF1A0F0E) : Colors.white)),
              ),
            ),
          ),
        );
    return Container(
      width: 480,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(color: const Color(0xEE1D2024), borderRadius: BorderRadius.circular(26)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(on ? t.soundAskOff : t.soundAskOn,
              style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
          const SizedBox(height: 18),
          choice(t.soundOnlyThis, true, () => _setSound(all: false)),
          const SizedBox(height: 12),
          choice(t.soundForAll, false, () => _setSound(all: true)),
        ],
      ),
    );
  }

  Widget _soundButton(SmileTexts t) {
    final on = _videoWithSound;
    return GestureDetector(
      onTap: _toggleSound,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 190,
            height: 190,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: on ? SmileTheme.primary : Colors.black.withValues(alpha: 0.6),
              border: Border.all(color: on ? SmileTheme.primary : Colors.white70, width: 4),
            ),
            child: Icon(on ? SmileIcons.soundOn : SmileIcons.soundOff, size: 92, color: Colors.white),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(14)),
            // The same words and switch as in the app (2026-12-12): it shows
            // the state -- "Ton aus" meant the action here, the state there.
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(t.tileVideoSound, style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600)),
                const SizedBox(width: 14),
                IgnorePointer(
                  child: Transform.scale(
                    scale: 1.3,
                    child: Switch(value: on, onChanged: (_) {}),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _titleBand(String text) => IgnorePointer(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
          color: Colors.black.withValues(alpha: 0.62),
          child: Text(
            text,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: SmileTheme.primary, fontSize: 30, fontWeight: FontWeight.w500, height: 1.3),
          ),
        ),
      );

  Widget _newFromPill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(color: SmileTheme.primary, borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: const TextStyle(color: Color(0xFF1A0F0E), fontSize: 22, fontWeight: FontWeight.w600)),
      );

  /// After "Merken": big enough to see from the sofa.
  Widget _heart(SmileTexts t, bool marked) => Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(28)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(marked ? SmileIcons.heartFilled : SmileIcons.heart, color: SmileTheme.primary, size: 120),
              const SizedBox(height: 12),
              Text(
                marked ? t.favoriteMarked : t.favoriteUnmarked,
                style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      );

  Widget _onThisDayPill(SmileTexts t, CachedMediaEntry entry) {
    final year = entry.takenOrSent.year;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      decoration: BoxDecoration(color: SmileTheme.primary, borderRadius: BorderRadius.circular(22)),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: t.onThisDayYears(DateTime.now().year - year), style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: ' · $year'),
        ]),
        style: const TextStyle(color: Color(0xFF2A0F0B), fontSize: 20),
      ),
    );
  }

  Widget _pausedPill(SmileTexts t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(SmileIcons.pause, color: Colors.white70, size: 22),
            const SizedBox(width: 8),
            Text(t.ctrlPause, style: const TextStyle(color: Colors.white70, fontSize: 18)),
          ],
        ),
      );

  /// The buttons this Frame's controls allow, in a fixed order (variant C,
  /// Ernst 2026-11-05): browsing big at the bottom in the middle, all the
  /// rest one below the other on the right edge -- the picture stays free.
  ({List<Widget> browse, List<Widget> rest}) _buttons(SmileTexts t) {
    final c = _controls;
    void act(VoidCallback action) {
      action();
      _keepBar();
    }

    // Three groups (2026-10-16): browse -- what plays -- mark and settings.
    final browse = <Widget>[
      if (c.back) _BigButton(big: true, icon: SmileIcons.previous, label: t.ctrlBack, onTap: () => act(() => _advance(-1))),
      if (c.pause)
        _BigButton(
          big: true,
          icon: _paused ? SmileIcons.playFilled : SmileIcons.pause,
          label: _paused ? t.ctrlPlay : t.ctrlPause,
          onTap: () => act(() => _setPaused(!_paused)),
        ),
      if (c.next) _BigButton(big: true, icon: SmileIcons.nextItem, label: t.ctrlNext, main: true, onTap: () => act(() => _advance(1))),
    ];
    // Also framed when the app chose it under "Was läuft" (Ernst 2026-10-27:
    // Lieblingsbilder played, the button looked off).
    final mode = _settings?.contentMode;
    final newestOn = _newestRound || (!_favoritesRound && mode == 'recent');
    final favoritesOn = _favoritesRound || (!_newestRound && mode == 'favorites');
    final playing = <Widget>[
      // On while its round runs: a tap ends it (2026-10-14).
      if (c.newest)
        _BigButton(rail: true, 
          icon: SmileIcons.newest,
          label: t.ctrlNewest,
          active: newestOn,
          onTap: () => act(_newestRound ? _endRound : _playNewest),
        ),
      if (c.favorites && (_hasFavorites || _favoritesRound))
        _BigButton(rail: true, 
          icon: favoritesOn ? SmileIcons.heartFilled : SmileIcons.heart,
          label: t.favorites,
          active: favoritesOn,
          onTap: () => act(_favoritesRound ? _endRound : _playFavorites),
        ),
      if (_canSwitchAlbum) _BigButton(rail: true, icon: SmileIcons.switchAlbum, label: t.ctrlAlbum, onTap: _pickChannel),
      if (c.overview) _BigButton(rail: true, icon: SmileIcons.overview, label: t.ctrlOverview, onTap: () => setState(_openGrid)),
    ];
    final own = <Widget>[
      if (c.favorite && _current != null)
        _BigButton(rail: true, 
          icon: _favoriteIds.contains(_current!.mediaItemId) ? SmileIcons.heartFilled : SmileIcons.heart,
          label: _favoriteIds.contains(_current!.mediaItemId) ? t.favoriteMarked : t.ctrlFavorite,
          heart: true,
          onTap: () => act(() => _toggleFavorite()),
        ),
      if (c.duration) _BigButton(rail: true, icon: SmileIcons.timer, label: t.ctrlDuration, onTap: _pickDuration),
      if (c.captions)
        _BigButton(rail: true, 
          icon: SmileIcons.caption,
          label: t.captionShort,
          active: _settings?.showCaptions ?? true,
          onTap: () => act(() => _changeSettings({'show_captions': !(_settings?.showCaptions ?? true)})),
        ),
      if (c.playback) _BigButton(rail: true, icon: SmileIcons.playback, label: t.settings, onTap: _openPlayback),
    ];
    return (browse: browse, rest: [...playing, ...own]);
  }

  /// Bottom middle: which level, and Zurück -- Pause -- Weiter, big.
  Widget _bar(SmileTexts t) {
    final browse = _buttons(t).browse;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xC0000000)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Which level this is (2026-10-17), right above the buttons.
            _levelLabel(t),
            if (browse.isNotEmpty) ...[
              const SizedBox(height: 14),
              _group(browse),
            ],
          ],
        ),
      ),
    );
  }

  /// Right edge: everything else, one below the other.
  Widget _rail(SmileTexts t) {
    final rest = _buttons(t).rest;
    if (rest.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, b) in rest.indexed) ...[if (i > 0) const SizedBox(height: 10), b],
      ],
    );
  }

  /// "Bedienstufe 3 · Einfach" -- or "Bedienung · Eigene Auswahl".
  Widget _levelLabel(SmileTexts t) {
    final level = _settings?.controlLevel;
    final name = switch (level) {
      1 => t.level1,
      2 => t.level2,
      3 => t.level3,
      4 => t.level4,
      5 => t.level5,
      _ => t.levelCustom,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: level == null ? '${t.controlLevel} · ' : '${t.controlLevel} $level · '),
          TextSpan(text: name, style: const TextStyle(color: SmileTheme.primary, fontWeight: FontWeight.w600)),
        ]),
        style: const TextStyle(color: Colors.white, fontSize: 18),
      ),
    );
  }

  /// A group of big buttons -- set apart by space only, no titles
  /// (2026-10-17).
  Widget _group(List<Widget> buttons) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, b) in buttons.indexed) ...[
            if (i > 0) const SizedBox(width: 12),
            b,
          ],
        ],
      );

  Future<Uint8List?> _bytesFor(String fileName) {
    final existing = _decrypted.remove(fileName);
    final future = existing ?? widget.cacheStore.readMedia(fileName);
    _decrypted[fileName] = future; // re-insert = most recently used
    // Not there yet (still downloading, 2026-12-01: a photo shown right after
    // pairing stayed black): never keep the miss, look again shortly.
    if (existing == null) {
      unawaited(future.then((bytes) {
        if (bytes != null || !identical(_decrypted[fileName], future)) return;
        _decrypted.remove(fileName);
        _missRetry ??= Timer(const Duration(seconds: 2), () {
          _missRetry = null;
          if (mounted) setState(() {});
        });
      }));
    }
    while (_decrypted.length > 40) {
      _decrypted.remove(_decrypted.keys.first);
    }
    return future;
  }

  /// The photo on screen: filling it or whole on a blurred copy, slowly
  /// zooming -- as set (migrations/0079, 2026-10-16).
  Widget _stage(CachedMediaEntry entry) {
    return FutureBuilder<Uint8List?>(
      key: ValueKey('stage_${entry.fileName}'),
      future: _bytesFor(entry.fileName),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return const SizedBox.expand();
        final settings = _settings;
        final slide = _slideNumber;
        final stage = SmilePhotoStage(
          image: MemoryImage(bytes),
          fillMode: SmileFillMode.parse(settings?.fillMode),
          // Stopped, the slow zoom carries on at the same speed -- or holds,
          // as set (migrations/0096). Zoomed by hand it holds.
          slowZoom: settings?.slowZoom ?? true,
          held: (_paused && !(settings?.pauseZoom ?? true)) || _zoomHeld,
          duration: Duration(seconds: settings?.slideshowIntervalSeconds ?? 10),
        );
        // Two-finger zoom only where the controls allow it (2026-12-28).
        if (!_controls.zoom) return stage;
        return SmileZoomView(
          doubleTap: false,
          zoomOutWhen: _zoomOut,
          onHold: (holding) => _onZoomHold(holding, slide),
          child: stage,
        );
      },
    );
  }

  Widget _photo(CachedMediaEntry entry, BoxFit fit) {
    // A video shows its poster frame here (grid view); photos themselves.
    final imageFile = entry.isVideo ? entry.posterFileName : entry.fileName;
    if (imageFile == null) return const ColoredBox(color: Colors.black);
    return FutureBuilder<Uint8List?>(
      key: ValueKey(imageFile),
      future: _bytesFor(imageFile),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return const SizedBox.expand();
        return Image.memory(bytes, fit: fit, gaplessPlayback: true);
      },
    );
  }

  Widget _buildGrid(SmileTexts t) {
    final items = _overviewItems;
    return Listener(
      onPointerDown: (_) => _armGridTimeout(),
      child: Column(
        children: [
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final entry = items[index];
                final favorite = _favoriteIds.contains(entry.mediaItemId);
                return GestureDetector(
                  key: ValueKey(entry.mediaItemId),
                  onTap: () => _openInSlideshow(entry),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _photo(entry, BoxFit.cover),
                      if (entry.isVideo) const Center(child: Icon(SmileIcons.play, size: 40, color: Colors.white70)),
                      // Its title, as in the slideshow (2026-10-17): while
                      // titles are on; room on the right for the heart.
                      if ((_settings?.showCaptions ?? true) && (entry.caption?.trim().isNotEmpty ?? false))
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: Container(
                              padding: EdgeInsets.fromLTRB(10, 6, _controls.favorite ? 60 : 10, 6),
                              color: Colors.black.withValues(alpha: 0.62),
                              child: Text(
                                entry.caption!.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: SmileTheme.primary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  height: 1.25,
                                ),
                              ),
                            ),
                          ),
                        ),
                      // A heart per photo (2026-10-14): a tap on it marks or
                      // takes back, a tap on the photo still opens it. Its
                      // tap area is big, so the photo isn't hit by mistake.
                      if (_controls.favorite)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _toggleFavorite(entry),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), shape: BoxShape.circle),
                                child: Icon(
                                  favorite ? SmileIcons.heartFilled : SmileIcons.heart,
                                  color: favorite ? SmileTheme.primary : Colors.white,
                                  size: 34,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16, top: 4),
              child: _BigButton(icon: SmileIcons.slideshow, label: t.frameBackToSlideshow, main: true, wide: true, onTap: _closeGrid),
            ),
          ),
        ],
      ),
    );
  }
}

/// A button for the Frame: big enough to hit without glasses, icon and word.
class _BigButton extends StatelessWidget {
  const _BigButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.main = false,
    this.wide = false,
    this.heart = false,
    this.active = false,
    this.big = false,
    this.rail = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool main;
  final bool wide;

  /// The "Merken" button: its heart in coral.
  final bool heart;

  /// Its round runs right now ("Neueste", "Lieblingsbilder"): framed in
  /// coral, a tap ends it.
  final bool active;

  /// Zurück -- Pause -- Weiter at the bottom: bigger (variant C).
  final bool big;

  /// On the right edge: icon and label side by side (variant C).
  final bool rail;

  @override
  Widget build(BuildContext context) {
    final fg = main ? const Color(0xFF1A0F0E) : (active ? SmileTheme.primary : Colors.white);
    final iconColor = heart ? SmileTheme.primary : fg;
    return Material(
      color: main ? SmileTheme.primary : const Color(0xEB1C1A1A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: active ? const BorderSide(color: SmileTheme.primary, width: 3) : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minWidth: big ? 150 : (rail ? 0 : 112), minHeight: big ? 124 : (rail ? 64 : 104)),
          padding: rail ? const EdgeInsets.symmetric(horizontal: 18, vertical: 12) : const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: rail || wide
              ? Row(
                  mainAxisSize: rail ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    Icon(icon, size: rail ? 30 : 36, color: iconColor),
                    SizedBox(width: rail ? 16 : 14),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: rail ? 19 : 22, fontWeight: rail ? FontWeight.w500 : FontWeight.w600, color: fg),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: big ? 48 : 40, color: iconColor),
                    const SizedBox(height: 8),
                    Text(label, style: TextStyle(fontSize: big ? 20 : 18, fontWeight: FontWeight.w500, color: fg)),
                  ],
                ),
        ),
      ),
    );
  }
}

/// One big choice in the Frame's sheets (display time, playback).
/// Every window on the Frame (Ernst 2026-11-19: Oma won't know to tap
/// outside): the title with a big "Fertig" button that always stays in
/// view, and it closes by itself after a minute nobody touches it. Each
/// change is saved at once -- "Fertig" only closes, nothing is lost.
class _FrameSheet extends StatefulWidget {
  const _FrameSheet({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  State<_FrameSheet> createState() => _FrameSheetState();
}

class _FrameSheetState extends State<_FrameSheet> {
  Timer? _idle;

  void _arm() {
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 1), () {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void dispose() {
    _idle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    return Listener(
      onPointerDown: (_) => _arm(),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 24, 24, 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white)),
                  ),
                  const SizedBox(width: 16),
                  Material(
                    color: SmileTheme.primary,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 16),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(SmileIcons.check, size: 28, color: Color(0xFF1A0F0E)),
                            const SizedBox(width: 10),
                            Text(t.done, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF1A0F0E))),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(child: widget.child),
          ],
        ),
      ),
    );
  }
}

/// One question as one bar (design A, Ernst 2026-11-19): the parts share
/// the width -- never wider than the screen -- and the chosen one is filled
/// with a check. A long label wraps onto a second line instead of scrolling.
class _ChoiceBar extends StatelessWidget {
  const _ChoiceBar({required this.parts});

  final List<(String, bool, VoidCallback)> parts;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: const Color(0xFF2A2D33), borderRadius: BorderRadius.circular(20)),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, (label, selected, onTap)) in parts.indexed) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                child: Material(
                  color: selected ? SmileTheme.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(15),
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (selected) ...[
                            const Icon(SmileIcons.check, size: 22, color: Color(0xFF1A0F0E)),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 20,
                                height: 1.2,
                                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                color: selected ? const Color(0xFF1A0F0E) : const Color(0xFFD6D9DE),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// An on/off setting as a real switch (design A): the whole row is the
/// tap target, the icon lights up while on.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.icon, required this.label, required this.value, required this.onTap});

  final IconData icon;
  final String label;
  final bool value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFF2A2D33),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
            child: Row(
              children: [
                Icon(icon, size: 26, color: value ? SmileTheme.primary : const Color(0xFF9AA1AA)),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
                const SizedBox(width: 10),
                Transform.scale(
                  scale: 1.2,
                  child: Switch(
                    value: value,
                    onChanged: (_) => onTap(),
                    activeThumbColor: Colors.white,
                    activeTrackColor: SmileTheme.primary,
                    inactiveThumbColor: const Color(0xFFCFD3D8),
                    inactiveTrackColor: const Color(0xFF4A4F57),
                    trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The code pad on the Frame (Kindersperre, migrations/0089): big keys,
/// four dots, nothing that shows the digits.
class _UnlockPad extends StatefulWidget {
  const _UnlockPad({required this.check, required this.tooMany});

  final bool Function(String code) check;
  final bool Function() tooMany;

  @override
  State<_UnlockPad> createState() => _UnlockPadState();
}

class _UnlockPadState extends State<_UnlockPad> {
  String _code = '';
  bool _wrong = false;

  void _press(String digit) {
    if (_code.length >= 4) return;
    setState(() {
      _code += digit;
      _wrong = false;
    });
    if (_code.length < 4) return;
    if (widget.check(_code)) {
      Navigator.of(context).pop(true);
    } else if (widget.tooMany()) {
      Navigator.of(context).pop(false);
    } else {
      setState(() {
        _code = '';
        _wrong = true;
      });
    }
  }

  Widget _key(Widget child, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.all(6),
        child: Material(
          color: const Color(0xFF303030),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: SizedBox(width: 92, height: 68, child: Center(child: child)),
          ),
        ),
      );

  Widget _digit(String d) => _key(Text(d, style: const TextStyle(color: Colors.white, fontSize: 30)), () => _press(d));

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    return Dialog(
      backgroundColor: const Color(0xFF1C1C1C),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _wrong ? t.unlockWrongCode : t.unlockEnterCode,
              style: TextStyle(color: _wrong ? SmileTheme.primary : Colors.white, fontSize: 24),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 4; i++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _code.length ? SmileTheme.primary : Colors.transparent,
                      border: Border.all(color: SmileTheme.primary, width: 2),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
              Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) _digit(d)]),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _key(const Icon(SmileIcons.close, color: Colors.white, size: 28), () => Navigator.of(context).pop(false)),
                _digit('0'),
                _key(const Icon(SmileIcons.back, color: Colors.white, size: 28), () {
                  if (_code.isNotEmpty) setState(() => _code = _code.substring(0, _code.length - 1));
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The hint on new photos: a pill whose coral border glows softly, to be
/// seen from across the room (2026-10-28).
class _GlowingHint extends StatefulWidget {
  const _GlowingHint({required this.child});

  final Widget child;

  @override
  State<_GlowingHint> createState() => _GlowingHintState();
}

class _GlowingHintState extends State<_GlowingHint> with SingleTickerProviderStateMixin {
  late final _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _glow,
        builder: (context, child) => Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 28, 12),
          decoration: BoxDecoration(
            color: const Color(0xE6141414),
            borderRadius: BorderRadius.circular(40),
            border: Border.all(color: SmileTheme.primary, width: 3),
            boxShadow: [
              BoxShadow(
                color: SmileTheme.primary.withValues(alpha: 0.25 + 0.35 * _glow.value),
                blurRadius: 12 + 20 * _glow.value,
                spreadRadius: 2 + 4 * _glow.value,
              ),
            ],
          ),
          child: child,
        ),
        child: widget.child,
      );
}
