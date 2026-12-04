import 'dart:ui' show Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/layout/flex_mode.dart';
import 'package:schul_manager_2/shared/layout/flex_layout.dart';

void main() {
  test('book-folded panels require readable physical widths', () {
    final geometry = JStudiosV047PaneGeometry.resolve(
      size: Size(780, 900),
      localFold: Rect.fromLTWH(385, 0, 10, 900),
      posture: JStudiosFlexPosture.book,
    );
    expect(geometry, isNotNull);
    expect(geometry!.information.width, greaterThanOrEqualTo(238));
    expect(geometry.controls.width, greaterThanOrEqualTo(238));
  });

  test('narrow book halves cannot force cramped double columns', () {
    final geometry = JStudiosV047PaneGeometry.resolve(
      size: const Size(520, 900),
      localFold: const Rect.fromLTWH(252, 0, 10, 900),
      posture: JStudiosFlexPosture.book,
    );
    expect(geometry, isNull);
  });
}
