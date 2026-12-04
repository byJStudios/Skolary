import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The navigation overlays content; only scroll tails reserve clearance.
/// Never pad the entire body, which would hide the backdrop behind the glass.
class JStudiosNavigationInsets extends InheritedWidget {
  const JStudiosNavigationInsets({
    super.key,
    required this.bottom,
    required super.child,
  });

  static const pillHeight = 72.0;
  static const pillTranslation = 9.0;
  static const minimumSafeBottom = 8.0;

  final double bottom;

  static double compactClearance(BuildContext context) {
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    // Scaffold's floating margin and the pill's own SafeArea can both
    // contribute to its vertical position. Include a small visual gap.
    return pillHeight +
        16 -
        pillTranslation +
        math.max(minimumSafeBottom, safe) +
        safe +
        12;
  }

  static double bottomOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<JStudiosNavigationInsets>()
          ?.bottom ??
      0;

  @override
  bool updateShouldNotify(JStudiosNavigationInsets oldWidget) =>
      bottom != oldWidget.bottom;
}
