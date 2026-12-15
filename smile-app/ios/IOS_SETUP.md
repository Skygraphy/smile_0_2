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
  `com.smile.smileApp`, deployment target iOS 15.0.
- Info.plist: display name "Smile", usage texts (camera, microphone, photo
  library read/add, contacts), background modes fetch + remote-notification.
- App icon: single 1024 px AppIcon-1024.png (coral #FF6F61, white S), drawn
  from android/.../drawable/ic_launcher_foreground.xml.
- Dart: every Android-only MethodChannel call and the Play-only plugins
  (play_install_referrer, in_app_update) already catch errors — on iOS those
  features silently do nothing instead of crashing.

## Plan (stages)

1. App starts on the iPhone: install Flutter on the Mac, clone, `flutter run`
   on the iPhone SE (free Apple account is enough at first, 7-day signing).
   Build with the live config:
   `--dart-define=SUPABASE_URL=https://wxuipqaozvgzthlgnbgz.supabase.co`
   `--dart-define=SUPABASE_PUBLISHABLE_KEY=<same as Android>`.
   Add the iOS app in the existing Firebase project (GoogleService-Info.plist).
2. Push: APNs key -> Firebase; sync-fanout must also send iOS-compatible
   silent pushes (content-available), additive only.
3. Native replacements: video shrink (AVFoundation), background upload,
   sounds.
4. Share extension, Universal Links (apple-app-site-association on
   smileapp.app), contacts, QR.
5. Frame mode on iOS (Guided Access, keep screen on; no autostart possible).
6. App Store Connect, RevenueCat iOS app, subscriptions, TestFlight, review.
   `UpdateGate.update()` still opens the Play Store — needs the App Store link.

## Limits

- Xcode 26.3 is the newest Xcode for this Mac. When Apple requires Xcode 27
  (probably spring 2027), builds/uploads move to a cloud Mac (Codemagic or
  GitHub Actions); this Mac then only runs the app on the iPhone.
