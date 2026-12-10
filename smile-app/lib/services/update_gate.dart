import 'dart:async';

import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smile_design_system/smile_design_system.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart' show supabase;

/// The minimum Smile version (migrations/0119, 2026-12-10): when a server
/// change can't stay compatible with older apps, app_config.min_app_version
/// is raised and an older phone shows "Es gibt ein neues Smile" instead of
/// quietly failing. Normally the minimum is empty and nothing happens.
class UpdateGate {
  UpdateGate._();

  static final ValueNotifier<bool> tooOld = ValueNotifier(false);
  static const _cacheKey = 'smile.min_app_version';

  /// Reads the minimum (offline: the last one seen) and compares.
  static Future<void> check() async {
    String? minimum;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      minimum = prefs.getString(_cacheKey);
    } catch (_) {}
    try {
      final row = await supabase.from('app_config').select('min_app_version').maybeSingle();
      minimum = row?['min_app_version'] as String?;
      if (minimum == null) {
        await prefs?.remove(_cacheKey);
      } else {
        await prefs?.setString(_cacheKey, minimum);
      }
    } catch (_) {
      // Offline or the server is busy: keep the last known minimum.
    }
    try {
      final version = (await PackageInfo.fromPlatform()).version;
      tooOld.value = isOlderThan(version, minimum);
    } catch (_) {}
  }

  /// True when [version] is older than [minimum]; no minimum is never too old.
  static bool isOlderThan(String? version, String? minimum) {
    if (version == null || minimum == null || minimum.isEmpty) return false;
    List<int> parts(String v) => v.split('+').first.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final a = parts(version), b = parts(minimum);
    for (var i = 0; i < (a.length > b.length ? a.length : b.length); i++) {
      final d = (i < a.length ? a[i] : 0) - (i < b.length ? b[i] : 0);
      if (d != 0) return d < 0;
    }
    return false;
  }

  /// Google's in-app update when Play offers one, else the store page.
  static Future<void> update() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable && info.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
        return;
      }
    } catch (_) {
      // Not installed from Play (a debug or side-loaded app): the store page.
    }
    const id = 'com.smile.smile_app';
    if (!await launchUrl(Uri.parse('market://details?id=$id'), mode: LaunchMode.externalApplication)) {
      await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=$id'), mode: LaunchMode.externalApplication);
    }
  }
}

/// Covers the whole app with "Es gibt ein neues Smile" while [UpdateGate.tooOld];
/// checks again whenever the app comes back to the front.
class UpdateGateOverlay extends StatefulWidget {
  const UpdateGateOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<UpdateGateOverlay> createState() => _UpdateGateOverlayState();
}

class _UpdateGateOverlayState extends State<UpdateGateOverlay> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(UpdateGate.check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(UpdateGate.check());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: UpdateGate.tooOld,
      builder: (context, tooOld, child) => tooOld ? const _UpdateRequired() : child!,
      child: widget.child,
    );
  }
}

class _UpdateRequired extends StatelessWidget {
  const _UpdateRequired();

  @override
  Widget build(BuildContext context) {
    final t = SmileTexts.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: SmileSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(22)),
                  alignment: Alignment.center,
                  child: Text('S', style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(height: 26),
                Text(
                  t.updateRequiredTitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: SmileSpacing.m),
                Text(
                  t.updateRequiredBody,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(onPressed: UpdateGate.update, child: Text(t.updateRequiredButton)),
                ),
                const SizedBox(height: SmileSpacing.m),
                Text(
                  t.updateRequiredNote,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
