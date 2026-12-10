import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../main.dart';

/// Human-facing push notifications (channel invites, channel shares, new
/// photos -- see the server-side callers this pairs with:
/// invite-channel-member, invite-channel-share, _shared/media-fanout.ts).
/// Unlike smile-frame's PushService, these are real notification payloads
/// (title/body) the OS shows automatically whenever the app isn't in the
/// foreground -- no background-isolate handling needed here.
class PushService {
  Future<void> requestPermission() async {
    try {
      await FirebaseMessaging.instance.requestPermission();
    } catch (_) {
      // Best-effort -- a denied/unavailable permission just means no
      // notifications are shown, never a reason to block the rest of the app.
    }
  }

  Future<String?> getToken() async {
    try {
      return await FirebaseMessaging.instance.getToken();
    } catch (_) {
      return null;
    }
  }

  /// Idempotent -- safe to call on every app start/auth-state change for
  /// the current session; `unique(user_id, fcm_token)` just refreshes
  /// `updated_at` if already registered.
  Future<void> registerCurrentToken() async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) return;
    final token = await getToken();
    if (token == null) return;
    // Which Smile this phone runs (migrations/0118, 2026-12-10): shows when
    // an old version is really gone before the server drops anything it needs.
    String? version;
    int? build;
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      build = int.tryParse(info.buildNumber);
    } catch (_) {}
    try {
      await supabase.from('user_push_tokens').upsert(
        {
          'user_id': userId,
          'fcm_token': token,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'app_version': ?version,
          'app_build': ?build,
        },
        onConflict: 'user_id,fcm_token',
      );
    } catch (_) {
      // Best-effort -- the next app start/foreground retries.
    }
  }
}
