import 'package:flutter/material.dart';
import 'package:smile_design_system/smile_design_system.dart';

import 'frame_mode.dart';
import 'services/frame_language.dart';
import 'screens/slideshow_screen.dart';

/// The app while this device is a Frame (FrameMode): only the slideshow,
/// as the former Smile-Frame app showed it. Unpaired, it becomes the
/// normal Smile app again.
class FrameModeApp extends StatelessWidget {
  const FrameModeApp({super.key});

  @override
  Widget build(BuildContext context) {
    // The Frame's own language (2026-11-10): set in the app, else the tablet's.
    return ValueListenableBuilder<String>(
      valueListenable: FrameLanguage.code,
      builder: (context, language, _) => MaterialApp(
        title: 'Smile',
        debugShowCheckedModeBanner: false,
        theme: SmileTheme.themeData,
        locale: Locale(language),
        localizationsDelegates: SmileTexts.localizationsDelegates,
        supportedLocales: SmileTexts.supportedLocales,
        // Small screens (an iPhone or a phone as Frame, 2026-12-23): the whole
        // Frame, sheets and dialogs included, is laid out as on a tablet and
        // shrunk evenly, so nothing overlaps. Tablets stay unchanged.
        builder: (context, child) => _FrameScale(child: child!),
        home: SlideshowScreen(onUnpaired: FrameMode.leave),
      ),
    );
  }
}

/// Lays the Frame out on a tablet-sized area and scales it down evenly
/// when the screen is smaller than a tablet (shortest side under
/// [_tabletSide] logical pixels). Touches are scaled along with it.
class _FrameScale extends StatelessWidget {
  const _FrameScale({required this.child});

  final Widget child;

  static const double _tabletSide = 700;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scale = mq.size.shortestSide / _tabletSide;
    if (scale >= 1 || scale <= 0) return child;
    final area = mq.size / scale;
    return FittedBox(
      fit: BoxFit.fill,
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: area.width,
        height: area.height,
        child: MediaQuery(
          data: mq.copyWith(
            size: area,
            devicePixelRatio: mq.devicePixelRatio * scale,
            padding: mq.padding / scale,
            viewPadding: mq.viewPadding / scale,
            viewInsets: mq.viewInsets / scale,
            systemGestureInsets: mq.systemGestureInsets / scale,
          ),
          child: child,
        ),
      ),
    );
  }
}
