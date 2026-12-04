import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';

void main() {
  testWidgets('calendar collapse handle keeps its top anchor mid-animation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(850, 780);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV065FloatingRail(
            collapseForCalendar: true,
            reduceMotion: false,
            child: const SizedBox(width: 82, height: 480),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final closed = tester
        .getTopLeft(find.byKey(const ValueKey('v065-rail-expand')))
        .dy;
    await tester.tap(find.byKey(const ValueKey('v065-rail-expand')));
    await tester.pump(const Duration(milliseconds: 65));
    final opening = tester
        .getTopLeft(find.byKey(const ValueKey('v065-rail-collapse')))
        .dy;
    expect((opening - closed).abs(), lessThan(16));
    await tester.pumpAndSettle();
    final opened = tester
        .getTopLeft(find.byKey(const ValueKey('v065-rail-collapse')))
        .dy;
    expect((opened - closed).abs(), lessThan(16));
    expect(tester.takeException(), isNull);
  });
}
