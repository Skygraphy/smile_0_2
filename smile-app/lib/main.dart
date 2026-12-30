import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'services/update_gate.dart';
import 'services/album_sounds.dart';
import 'services/test_media.dart';
import 'services/tips.dart';
import 'services/perf.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/supabase_config.dart';
import 'screens/channel_feed_screen.dart';
import 'screens/album_info_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'screens/news_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'services/feedback_service.dart';
import 'services/screen_report.dart';
import 'screens/feedback_screen.dart';
import 'screens/intro_screen.dart';
import 'screens/profile_setup_screen.dart';
import 'screens/space_info_screen.dart';
import 'services/profile_service.dart';
import 'services/foreground_notifications.dart';
import 'services/push_service.dart';
import 'services/sync_bus.dart';
import 'services/offline.dart';
import 'services/offline_http_client.dart';
import 'widgets/offline_hint.dart';
import 'services/video_prefetcher.dart';
import 'services/invite_links.dart';
import 'services/app_language.dart';
import 'services/share_in.dart';
import 'services/upload_queue.dart';
import 'frame/frame.dart' as frame;
import 'package:flutter/services.dart';
import 'package:smile_design_system/smile_design_system.dart';
import 'widgets/friendly_error.dart';

final supabase = Supabase.instance.client;

/// App-wide SnackBars (screens without their own ScaffoldMessenger context).
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Lets tap-to-navigate push outside any widget's own BuildContext (a
/// backgrounded-tap or a cold-start-via-notification handler runs before
/// any screen exists yet).
final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Inter and Phosphor from the app itself, never from Google (2026-11-10).
  SmileFonts.setUp();
  // The chosen language, else the phone's (2026-11-10).
  await AppLanguage.load();
  Perf.mark('main');
  // Never Flutter's red error screen for people (2026-10-11): a part that
  // fails to build stays empty; the error goes to the log (and Crashlytics).
  ErrorWidget.builder = (details) {
    debugPrint('SmileBuildError: ${details.exception}');
    return const SizedBox.shrink();
  };
  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
    // Every screen also works offline with what it showed last (2026-10-09).
    httpClient: OfflineCachingClient(currentUserId: () {
      try {
        return Supabase.instance.client.auth.currentUser?.id;
      } catch (_) {
        return null;
      }
    }),
  );
  Perf.mark('supabase ready');
  // Never stuck at the start (2026-10-12: on the P610 Firebase failed to
  // start and the app hung on its splash): without Firebase it runs on,
  // only without push and crash reports.
  var firebaseReady = false;
  try {
    await Firebase.initializeApp();
    firebaseReady = true;
    // Monitoring stage 2 (2026-10-07): crashes and uncaught errors reach
    // Firebase Crashlytics, so we learn about them without anyone reporting.
    // Not the test app (2026-10-21): its runs are no crashes of real users,
    // and the test chapters must see their errors themselves.
    if (smileTestMode) {
      unawaited(FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(false));
    } else {
      FlutterError.onError = (details) {
        ErrorTrail.record(details.exception);
        FirebaseCrashlytics.instance.recordFlutterFatalError(details);
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        ErrorTrail.record(error);
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
        return true;
      };
      unawaited(FirebaseCrashlytics.instance.setCustomKey('app', 'smile-app'));
    }
  } catch (e) {
    debugPrint('SmileStart: Firebase failed: $e');
  }
  try {
    await ForegroundNotifications.init(onTap: openNotificationTarget);
  } catch (e) {
    debugPrint('SmileStart: notifications failed: $e');
  }
  Perf.mark('firebase + notifications ready');
  // One app for person and Frame (2026-10-11).
  await frame.FrameMode.detect();
  if (firebaseReady) {
    try {
      await _listenToPushes();
    } catch (e) {
      debugPrint('SmileStart: push failed: $e');
    }
  }
  // Silent sync pushes only reach onMessage while in the foreground --
  // anything that changed while backgrounded is caught up here instead.
  _resumeListener = AppLifecycleListener(
    onResume: () {
      SyncBus.emit(const SyncEvent.everything());
      unawaited(UploadQueue.instance.process());
      unawaited(FeedbackService.instance.flushPending());
      unawaited(ForegroundNotifications.clearAll());
    },
  );
  // Opening the app counts as having seen its notifications (icon badge).
  unawaited(ForegroundNotifications.clearAll());
  // While open: the same sync signals, live (works where silent pushes are
  // throttled -- iOS). Push above stays for when the app is closed.
  LiveSyncChannel.start();
  // In WLAN, new videos are downloaded ahead of time for offline (2026-10-10).
  VideoPrefetcher.start();
  // Photos/videos still waiting to be sent go out (2026-10-11).
  unawaited(UploadQueue.instance.start());
  // Hilfe & Feedback sent without internet (2026-11-20).
  unawaited(FeedbackService.instance.flushPending());
  // Invites as links (smileapp.app/i/…), also brought along by the store
  // (2026-10-17) -- taken by HomeShell once someone is signed in.
  unawaited(InviteLinks.start());
  // Photos and videos shared from other apps (2026-11-09) -- taken by
  // HomeShell once someone is signed in; never on a Frame.
  // A Frame that becomes the app again (deleted, 2026-12-30) takes them
  // from then on, without a restart of Smile.
  void startShareIn() {
    if (frame.FrameMode.active.value != true) unawaited(ShareIn.start());
  }
  startShareIn();
  frame.FrameMode.active.addListener(startShareIn);
  // "Screenshot melden" (2026-11-21): a screenshot in Smile offers to
  // report it; never on a Frame. Like share-in: also once a Frame becomes
  // the app again (2026-12-30).
  void startScreenReport() {
    if (frame.FrameMode.active.value == true) return;
    ScreenReport.start(
      navigator: navigatorKey,
      open: (picture, screen) => navigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => FeedbackScreen(initialImages: [picture], screen: screen)),
      ),
    );
  }
  startScreenReport();
  frame.FrameMode.active.addListener(startScreenReport);
  // Tips on or off (2026-10-18).
  unawaited(Tips.load());
  // "Töne im Album" on or off (2026-10-27).
  unawaited(AlbumSounds.load());
  Perf.mark('runApp');
  runApp(const SmileRoot());
}

/// Pushes: a Frame just syncs, a person's phone reloads or shows them.
Future<void> _listenToPushes() async {
  FirebaseMessaging.onBackgroundMessage(frame.firebaseMessagingBackgroundHandler);
  FirebaseMessaging.onMessage.listen((message) {
    // A Frame: "sync now", or a command from the app's remote control.
    if (frame.FrameMode.active.value == true) {
      frame.PushSyncSignal.handle(message.data);
      return;
    }
    // Silent cross-device sync (sync-fanout) -- never shown, just reloads
    // whatever is on screen.
    if (message.data['type'] == 'sync') {
      SyncBus.emit(SyncEvent.fromPush(message.data));
      return;
    }
    // FCM only displays notifications itself while the app is in the
    // background -- while it is open, show the same as a real one.
    unawaited(ForegroundNotifications.show(message));
  });
  // Tapped while the app was backgrounded (not killed).
  FirebaseMessaging.onMessageOpenedApp.listen((message) => openNotificationTarget(message.data));
  // A token that arrives later is saved right away (2026-12-21, approved by
  // Ernst): on iOS the first start right after the permission often had no
  // token yet (APNs not ready), so the phone only got pushes from its second
  // start on. Also covers a rotated token. Not on a Frame -- it is no person.
  FirebaseMessaging.instance.onTokenRefresh.listen((_) {
    if (frame.FrameMode.active.value == true) return;
    unawaited(PushService().registerCurrentToken());
  });
  // Tapped while the app was fully killed -- the tap is what launched it,
  // so this has to be checked once explicitly rather than via a stream.
  final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
  if (initialMessage != null) openNotificationTarget(initialMessage.data);
}

/// Started by Android's WorkManager (UploadWorker.kt) when Smile itself
/// isn't running: sends what still waits in the upload queue, like
/// WhatsApp does with messages written offline (2026-10-11).
@pragma('vm:entry-point')
Future<void> uploadQueueWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  var left = 1;
  try {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
    );
    left = await UploadQueue.instance.runInBackground();
  } catch (e) {
    debugPrint('SmileQueue: background run failed: $e');
  }
  await const MethodChannel('smile/upload_queue').invokeMethod<void>('finished', left);
}

/// Person or Frame (FrameMode) -- the whole app switches when a device is
/// paired as a Frame or unpaired again.
class SmileRoot extends StatelessWidget {
  const SmileRoot({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool?>(
      valueListenable: frame.FrameMode.active,
      builder: (context, isFrame, _) => isFrame == true ? const frame.FrameModeApp() : const SmileApp(),
    );
  }
}

// ignore: unused_element -- held only so the listener isn't garbage-collected.
AppLifecycleListener? _resumeListener;

/// Routes a tapped notification -- see invite-channel-member,
/// invite-channel-share, invite-space-co-owner, transfer-space-ownership,
/// notify-event, and _shared/media-fanout.ts for the
/// `type`/`channel_id`+`channel_name`/`space_id`+`space_name` data shapes
/// (a payload only ever carries the pair relevant to its own `type`, never
/// both). Best-effort: an unrecognized/incomplete payload just does
/// nothing rather than crashing whatever screen happens to be showing --
/// each case below re-checks its own required field(s) instead of one
/// blanket guard up front, since different types need different fields.
void openNotificationTarget(Map<String, dynamic> data) {
  final type = data['type'] as String?;
  if (type == null) return;
  final navigator = navigatorKey.currentState;
  if (navigator == null) return;

  final channelId = data['channel_id'] as String?;
  final channelName = data['channel_name'] as String? ?? '';
  final spaceId = data['space_id'] as String?;
  final spaceName = data['space_name'] as String? ?? '';

  switch (type) {
    case 'channel_membership_invite':
    case 'channel_share_invite':
    case 'space_co_owner_invite':
    case 'frame_admin_invite':
    // "Darf Alben anlegen" by invitation (migrations/0110).
    case 'album_creator_invite':
    // An album creator suggests someone new (migrations/0111): decided there.
    case 'invite_proposal':
    // migrations/0057: someone asks to join / see an album -- decided there.
    case 'request_created':
      // The recipient isn't a channel member (or hasn't linked their Space,
      // or accepted the co-owner invite) yet -- can't view the target
      // itself before accepting, so this opens their invite inbox instead.
      navigator.push(MaterialPageRoute(builder: (_) => NewsScreen()));
    case 'new_photo':
    // Marked as a Lieblingsbild on a Frame (2026-11-05): into the album.
    case 'frame_favorite':
    case 'photo_deleted':
    case 'media_failed':
      if (channelId == null) return;
      navigator.push(
        MaterialPageRoute(builder: (_) => ChannelFeedScreen(channelId: channelId, channelName: channelName)),
      );
    case 'membership_invite_decided':
    case 'membership_request_decided':
    case 'share_invite_decided':
    case 'share_request_decided':
    // notify-event: who sees the channel changed -- the roster is where
    // the owner can end the share if they don't want that.
    case 'share_audience_changed':
    case 'share_ended_for_owner':
    // Made by someone with "Darf Alben anlegen" (migrations/0109): the
    // managers are asked which Frame it should go on.
    case 'album_created' when data['offer_frames'] == '1':
      if (channelId == null) return;
      navigator.push(
        MaterialPageRoute(builder: (_) => AlbumInfoScreen(channelId: channelId, channelName: channelName, offerFrames: true)),
      );
    case 'member_left':
    case 'proposal_decided':
    case 'album_created':
    case 'album_renamed':
    case 'request_expired':
      // The outcome (who's now a member, what's now shared) shows up in
      // the roster -- more useful to land on than the feed itself.
      if (channelId == null) return;
      navigator.push(
        MaterialPageRoute(builder: (_) => AlbumInfoScreen(channelId: channelId, channelName: channelName)),
      );
    // Hilfe & Feedback (migrations/0114): worked on in the Verwaltung on
    // smileapp.app -- the push opens that report there in the browser.
    case 'feedback':
      final id = data['report_id'] as String?;
      final url = 'https://smileapp.app/verwaltung${id == null ? '' : '#meldung-$id'}';
      unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
    case 'space_ownership_transferred':
      if (spaceId == null) return;
      navigator.push(MaterialPageRoute(builder: (_) => SpaceInfoScreen(spaceId: spaceId, spaceName: spaceName)));
    case 'space_co_owner_invite_decided':
    case 'album_creator_decided':
    case 'co_admin_stepped_down':
    case 'frame_changed':
    case 'frame_deleted':
    case 'co_admin_invite_expired':
      if (spaceId == null) return;
      navigator.push(
        MaterialPageRoute(builder: (_) => SpaceInfoScreen(spaceId: spaceId, spaceName: spaceName)),
      );
  }
}

class SmileApp extends StatelessWidget {
  const SmileApp({super.key});

  @override
  Widget build(BuildContext context) {
    // The app's language (2026-11-10): chosen, else the phone's.
    return ValueListenableBuilder<String?>(
      valueListenable: AppLanguage.choice,
      builder: (context, _, _) => MaterialApp(
      title: 'Smile',
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: SmileTheme.themeData,
      // All Smile terms come from SmileTexts; the Material/Cupertino
      // delegates make built-in widgets speak the same language.
      locale: Locale(AppLanguage.effective),
      localizationsDelegates: SmileTexts.localizationsDelegates,
      supportedLocales: SmileTexts.supportedLocales,
      // Offline: one quiet hint on every screen (2026-10-09).
      // The whole app inside one boundary: "Screenshot melden" pictures it.
      builder: (context, child) => RepaintBoundary(
        key: ScreenReport.boundaryKey,
        // Too old for the server (migrations/0119): "Es gibt ein neues Smile".
        child: UpdateGateOverlay(child: OfflineHintOverlay(child: child ?? const SizedBox.shrink())),
      ),
      navigatorObservers: [ScreenReport.observer],
      home: AuthGate(),
      ),
    );
  }
}

/// Switches between the login flow and the authenticated app based on the
/// current Supabase Auth session. Supabase's own auth-state stream (not a
/// manual navigation call) drives the switch, so a successful OTP
/// verification, a restored session on cold start, and a sign-out all route
/// through the same path.
class AuthGate extends StatelessWidget {
  AuthGate({super.key, PushService? pushService}) : pushService = pushService ?? PushService();

  final PushService pushService;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: supabase.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = snapshot.data?.session ?? supabase.auth.currentSession;
        if (session != null) {
          // Fire-and-forget, idempotent (unique(user_id, fcm_token) just
          // refreshes updated_at if already registered) -- runs again on
          // every auth-state change, which is fine, not just once at
          // cold start, so a token obtained after this widget first built
          // (permission granted later, token rotated) still gets saved.
          unawaited(pushService.requestPermission().then((_) => pushService.registerCurrentToken()));
          // Keyed by user id so signing out and back in as someone else
          // (common on a shared test device) re-checks that person's own
          // profile instead of reusing the previous user's cached state.
          return _ProfileGate(key: ValueKey(session.user.id));
        }
        return const LoginScreen();
      },
    );
  }
}

/// Every user needs at least a display name (migrations/0029's not-null
/// profiles.display_name) before using the rest of the app -- an avatar
/// is optional, SmileAvatar's initials fallback covers that half of the
/// requirement automatically. Shown once per account, right after the
/// auth session exists but before SpacesScreen, then never again once a
/// profiles row exists.
class _ProfileGate extends StatefulWidget {
  const _ProfileGate({super.key});

  @override
  State<_ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<_ProfileGate> {
  final _profileService = ProfileService();
  bool _isLoading = true;
  bool _hasProfile = false;
  String? _errorMessage;

  /// Just set up the profile: the short introduction comes next, once
  /// (2026-11-05).
  bool _showIntro = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    final userId = supabase.auth.currentUser?.id;
    final okKey = 'profile_ok_$userId';
    // Set up before on this phone: straight to the albums, the check runs
    // behind (2026-10-12: it held the start up by ~0.5 s every time).
    if (await Offline.read(okKey) == 'yes' && mounted) {
      setState(() {
        _hasProfile = true;
        _isLoading = false;
      });
      unawaited(_profileService.getMyProfile().then((profile) {
        // Gone on the server after all (e.g. reset): set it up again.
        if (profile == null && mounted) setState(() => _hasProfile = false);
      }).catchError((Object _) {}));
      return;
    }
    try {
      final profile = await _profileService.getMyProfile();
      Perf.mark('profile loaded');
      if (profile != null) unawaited(Offline.write(okKey, 'yes'));
      if (!mounted) return;
      setState(() {
        _hasProfile = profile != null;
        _isLoading = false;
      });
    } catch (e) {
      // Offline with a profile set up before: just start -- the albums and
      // photos last loaded are on the phone (2026-10-09).
      if (Offline.noteFailure(e) && await Offline.read(okKey) == 'yes') {
        if (!mounted) return;
        setState(() {
          _hasProfile = true;
          _isLoading = false;
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = SmileTexts.of(context).profileLoadError(errorReason(context, e));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_errorMessage != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_errorMessage!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(onPressed: _check, child: Text(SmileTexts.of(context).retry)),
              ],
            ),
          ),
        ),
      );
    }
    if (!_hasProfile) {
      return ProfileSetupScreen(
        profileService: _profileService,
        onDone: () => setState(() {
          _hasProfile = true;
          _showIntro = true;
        }),
      );
    }
    if (_showIntro) return IntroScreen(onDone: () => setState(() => _showIntro = false));
    return const HomeShell();
  }
}
