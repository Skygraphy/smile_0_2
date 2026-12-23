import 'package:flutter/widgets.dart';

/// Tablets (decided 2026-12-12): on wide screens the content of a page runs
/// in one centred column instead of being stretched over 1900 pixels. The
/// app bar and floating buttons stay at the edges; phones are unchanged.
class SmileReadableWidth {
  SmileReadableWidth._();

  /// From this width on, the column kicks in (X200, P610 in landscape).
  static const breakpoint = 840.0;

  /// The column's width.
  static const maxWidth = 760.0;

  /// True on a screen wide enough for the column.
  static bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= breakpoint;

  /// The extra space left and right of the column (0 on phones). Put it in
  /// a scroll view's padding, so the whole screen still scrolls.
  static double side(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return width >= breakpoint ? (width - maxWidth) / 2 : 0;
  }

  /// [base] plus the space left and right of the column, and below it the
  /// room for the Android navigation bar (2026-12-23: the last rows of long
  /// lists sat under it).
  static EdgeInsets padding(BuildContext context, [EdgeInsets base = EdgeInsets.zero]) {
    final extra = side(context);
    return base.copyWith(
      left: base.left + extra,
      right: base.right + extra,
      bottom: base.bottom + MediaQuery.paddingOf(context).bottom,
    );
  }
}
