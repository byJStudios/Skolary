import 'package:flutter/foundation.dart';

enum JStudiosViewport { cover, inner, desktop }

/// Width-based foldable adaptation; does not claim to detect hinge posture.
/// The actual hinge/Flex Mode integration follows in v0.4.6.
@immutable
class JStudiosV045Foldable {
  const JStudiosV045Foldable._();

  static const double innerWindowMinWidth = 600;
  static const double desktopWindowMinWidth = 1000;

  // The content pane is narrower than the entire unfolded display because
  // the Fold6 navigation rail has its own width.
  static const double bookDashboardMinWidth = 560;
  static const double settingsSplitMinWidth = 550;

  static JStudiosViewport fromWindowWidth(double width) {
    if (width < innerWindowMinWidth) return JStudiosViewport.cover;
    if (width < desktopWindowMinWidth) return JStudiosViewport.inner;
    return JStudiosViewport.desktop;
  }

  static bool useBookDashboard(double contentWidth) =>
      contentWidth >= bookDashboardMinWidth;

  static bool useSettingsSplit(double contentWidth) =>
      contentWidth >= settingsSplitMinWidth;
}
