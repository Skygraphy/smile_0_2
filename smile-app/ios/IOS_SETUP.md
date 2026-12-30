# Smile on iOS — handover

Status 2026-12-15. The iOS work continues on a Mac (MacBook Pro 2019, Intel,
macOS Sequoia 15.8.3, Xcode 26.3 Universal). Android work stays on Windows.

## Ground rules (same as on Windows)

- Talk German with Ernst, address him with "du".
- Show an HTML preview before any UI change.
- Ask before commits, pushes and live deploys.
- Server changes are additive and backward-compatible only (Android devices
  depend on them).
- Never show technical error text in the app; Frame code stays in lib/frame.
- The Android build must not change because of iOS work. Do not let
  `flutter create` or `pub get` upgrade pubspec.lock (revert it if it does).

## Done

- `flutter create --platforms=ios` (Flutter 3.47.1), bundle id
  `app.smileapp.smile`, deployment target iOS 15.0.
- Info.plist: display name "Smile", usage texts (camera, microphone, photo
  library read/add, contacts), background modes fetch + remote-notification.
- App icon: single 1024 px AppIcon-1024.png (coral #FF6F61, white S), drawn
  from android/.../drawable/ic_launcher_foreground.xml.
- Dart: every Android-only MethodChannel call and the Play-only plugins
  (play_install_referrer, in_app_update) already catch errors — on iOS those
  features silently do nothing instead of crashing.

## Stage 1 learnings (2026-12-19)

- Bundle id is `app.smileapp.smile` (reverse of smileapp.app):
  `com.smile.smileApp` was already taken at Apple. Android keeps
  `com.smile.smile_app`.
- Signing: paid Apple Developer team "Ernst Schiener", `DEVELOPMENT_TEAM =
  J3VJ7T9RXC` in the Runner configs. No 7-day limit. iPhone SE registered.
- Firebase: iOS app "Smile iOS" in project smile-0-2,
  Runner/GoogleService-Info.plist is in the Runner target (resources).
- Xcode 26.3 works with the iPhone on iOS 27.3 (developer mode + DDI fine).
- Mac setup: Flutter 3.47.1 in ~/development/flutter (PATH in
  ~/.bash_profile), CocoaPods 1.17 via Homebrew, `LANG=en_US.UTF-8`.
- A debug build only starts from Flutter tooling (`flutter run`); to use the
  app by tapping it, build `flutter build ios --release` with the
  dart-defines and install it with
  `xcrun devicectl device install app --device <id> build/ios/iphoneos/Runner.app`.
- White screen fixed natively: with the scene-based start (SceneDelegate,
  `didInitializeImplicitFlutterEngine`) plugins register after launch, so
  firebase_messaging never saw "did finish launching" and
  `getInitialMessage()` in main() never returned (runApp not reached).
  Runner/AppDelegate.swift now hands that one event to the plugin. No Dart
  change.
- Rule: during iOS work only iOS files are changed. Anything Android also
  uses (lib/, pubspec, server) only after Ernst explicitly approves.
- If a new iPhone is used, build once with `xcodebuild ... -destination
  id=<udid> -allowProvisioningUpdates -allowProvisioningDeviceRegistration`
  (or Run from Xcode) so the device is added to the profile.

## Stage 2 learnings (2026-12-21)

- APNs auth key "Smile APNs" (.p8, Sandbox & Production) uploaded in
  Firebase for "Smile iOS" (development and production slot).
- Runner/Runner.entitlements: `aps-environment = development` (Xcode
  switches to production when archiving for TestFlight/App Store).
- AppDelegate.swift sets `UNUserNotificationCenter.current().delegate =
  self`: otherwise firebase_messaging was the only delegate and answered
  "present nothing" for Smile's own foreground banner.
- Approved by Ernst: lib/services/foreground_notifications.dart got
  DarwinInitializationSettings (no own permission request) and
  DarwinNotificationDetails; Android settings unchanged.
- Approved by Ernst, live: _shared/fcm.ts `sendDataMessage` adds an `apns`
  block (background push, content-available). Deployed only sync-fanout
  (testsuite, then live); the other users of fcm.ts send to Frames only and
  were not redeployed. Live push tokens stayed (no INVALID_ARGUMENT pruning).
- Tested on the SE 3: banners in background and with the app open.
- iOS quirk: right after the permission the APNs token may not be there yet;
  the first start then registered no FCM token, the next start did. Fixed
  (approved by Ernst): main.dart listens to `onTokenRefresh` and saves the
  token at once (not on a Frame). Tested with a fresh install on the SE 3.
## Stage 3 learnings (2026-12-21)

- Native channels live in Runner/*.swift and are registered in
  AppDelegate.didInitializeImplicitFlutterEngine (registrar "SmileNative").
  Same channel names, methods and answers as the Kotlin side, so the Dart
  code stays unchanged.
- Video shrink: Runner/VideoCompressor.swift ("smile/video_compress",
  compress + takenAt). AVAssetReader/Writer, H.264 + AAC stereo 44.1 kHz,
  short side and bitrate from "Videos senden", HDR -> SDR (BT.709 video
  composition), upright pixels. The CI composition handler already gets
  upright frames (checked on the Mac with a rotated test video).
  Tested on the SE 3: 11.7 s portrait video -> 480x854, 2.3 MB, taken_at
  set, plays upright with sound on iPhone and S26.
- Album sounds: Runner/AlbumSounds.swift ("smile/sounds", play
  send/receive), same wav files copied to Runner/. System sounds: silent
  with the ring/silent switch on, ringer volume, no effect on a playing
  video's audio session; never on a Frame (frame_mode marker file).
  Tested on the SE 3: plop after sending, receive tone, silent when muted.
- Background upload: Runner/UploadQueueBackground.swift ("smile/upload_queue",
  schedule/cancel). Two layers: (a) leaving the app with a full queue asks
  iOS for extra time (beginBackgroundTask) and the running app keeps
  sending; (b) a BGProcessingTask (id app.smileapp.smile.upload_queue,
  network required, Info.plist: UIBackgroundModes "processing" +
  BGTaskSchedulerPermittedIdentifiers) -- if the app is still alive it is
  asked to "process", otherwise a headless engine runs the Dart entry point
  uploadQueueWorker, which answers "finished" with what is left.
  iOS decides when (b) runs (often only while charging/idle).
  Tested on the SE 3: (a) a 55 s video arrived on the S26 after the app went
  to the background; (b) the headless engine started, ran the worker and
  reported back (via a temporary launch flag, since removed).
- Screen: Runner/SmileScreen.swift. "smile/screen" keepOn ->
  isIdleTimerDisabled (never on a Frame); orientation sensor/portrait/
  landscape/system -> AppDelegate's supportedInterfaceOrientationsFor plus
  requestGeometryUpdate. iOS's own rotation lock always wins (unlike
  Android's "turns even when auto-rotate is off").
  "smile/screen_capture": userDidTakeScreenshotNotification -> "captured"
  (only while active, never on a Frame).

## Stage 4 learnings (2026-12-30)

- Universal Links: Runner.entitlements `applinks:smileapp.app`, Info.plist
  `FlutterDeepLinkingEnabled false` (app_links handles them, as on Android).
  docs/.well-known/apple-app-site-association (live on the website) lists
  /i/*, /@*, /g/* for J3VJ7T9RXC.app.smileapp.smile. Tested: an invite link
  opens Smile directly.
- Share extension (ShareExtension/, target "ShareExtension", bundle
  app.smileapp.smile.ShareExtension, embedded via "Embed Foundation
  Extensions" before "Thin Binary"): no UI of its own. It copies the shared
  photos (HEIC/PNG -> JPEG, metadata kept) and videos into the App Group
  group.app.smileapp.smile/shared_in (hidden name first, then renamed) and
  opens Smile via the URL scheme smileapp-share://open. An extension must be
  built with APPLICATION_EXTENSION_API_ONLY, so UIApplication.open is not
  available: the URL is opened through the responder chain
  (openURL:options:completionHandler: via selector).
- Runner/ShareInbox.swift: "smile/share_in" with the contract of ShareIn.kt
  ("take" moves the files into Caches/shared_in and returns their paths;
  "available" on didBecomeActive). On a Frame the files are dropped.
- New capabilities (App Group, Associated Domains, the extension's App ID)
  were registered with one
  `xcodebuild ... -allowProvisioningUpdates -allowProvisioningDeviceRegistration build`
  in ios/ before the flutter build.
- Tested on the SE 3: photo and video shared from Photos arrive ("Senden
  an ..."), invite link, QR code, contacts.
- Known gap (shared Dart, same on Android): main.dart starts ShareIn only
  when the app does not start as a Frame. A device that stops being a Frame
  without restarting Smile ignores shares until Smile restarts.
- Seen while testing, not an iOS issue: a Space with more active Frames than
  its plan covers gets nothing newer than the pairing on the newest Frame
  (frame_photos_until) -- Bergoma: plan for 1 Frame, "Küche" + "X200".

## Stage 5 (Frame) so far (2026-12-22)

- Runner/FrameWindow.swift, same contract as MainActivity.kt / FrameChime.kt:
  "smile/frame_window" setFrameMode -> isIdleTimerDisabled; setDim ->
  UIScreen brightness 0.01 and back (value from before kept in
  UserDefaults); setOrientation -> SmileScreen; uptimeMs (kern.boottime);
  toJpeg; videoFrame (AVAssetImageGenerator). "smile/frame_chime" play ->
  frame_new.wav (copied from Android) via AVAudioPlayer, category playback
  + mixWithOthers (also with the silent switch on, like a Frame's videos).
- Approved by Ernst, live: notify-frame, frame-live, health-check redeployed
  (testsuite, then live) so pushes to a Frame carry the apns block. Live
  sources matched the repo except fcm.ts. delete-account and delete-frame
  NOT redeployed: they would also take along changed push texts
  (_shared/push-texts*.ts) that were never deployed there -- not ours to ship.
  So an iOS Frame learns of its deletion by its next sync, not by push.
- On the device: Auto-Lock "Never", Guided Access on (Accessibility). iOS
  cannot show an app over the lock screen or start it after a reboot.
- Tested 2026-12-22 on the SE 3 as Frame "iPhone Frame" (Testspace, owner
  iphone.se3@skygraphy.com): photos and video arrive fast with chime and
  sound, live look, rotate with the Frame, Nachtruhe dark and back, screen
  stays on, battery/charging reported. Also tested: the SE 3 as the app
  setting up and managing an Android Frame (P610 "Test Frame", live look).
- Open: device_model stays empty for an iOS Frame (the P610 reports
  "samsung SM-P610") -- cosmetic, would need a change in lib/frame.
- Test setup hint: a Frame made with "Dieses Gerät" belongs to the account
  that was signed in there; to manage it from another phone, sign in with
  that account or invite the other account into the Space first.

## Plan (stages)

1. (done 2026-12-19, see learnings) App starts on the iPhone: install Flutter on the Mac, clone, `flutter run`
   on the iPhone SE (free Apple account is enough at first, 7-day signing).
   Build with the live config:
   `--dart-define=SUPABASE_URL=https://wxuipqaozvgzthlgnbgz.supabase.co`
   `--dart-define=SUPABASE_PUBLISHABLE_KEY=<same as Android>`.
   Add the iOS app in the existing Firebase project (GoogleService-Info.plist).
2. (done 2026-12-21, see learnings) Push: APNs key -> Firebase; sync-fanout must also send iOS-compatible
   silent pushes (content-available), additive only.
3. (done 2026-12-22, see learnings) Native replacements: video shrink (AVFoundation), background upload,
   sounds, screen.
4. (done 2026-12-30, see learnings) Share extension, Universal Links (apple-app-site-association on
   smileapp.app), contacts, QR.
5. (done 2026-12-22, see Stage 5) Frame mode on iOS (Guided Access, keep screen on; no autostart possible).
6. App Store Connect, RevenueCat iOS app, subscriptions, TestFlight, review.
   `UpdateGate.update()` still opens the Play Store — needs the App Store link.

## Limits

- Xcode 26.3 is the newest Xcode for this Mac. When Apple requires Xcode 27
  (probably spring 2027), builds/uploads move to a cloud Mac (Codemagic or
  GitHub Actions); this Mac then only runs the app on the iPhone.
