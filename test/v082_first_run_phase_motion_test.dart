import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/features/onboarding/first_run_frame.dart';

void main() {
  testWidgets('internal setup route has no parallel platform transition', (
    tester,
  ) async {
    late PageRoute<String> route;
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                route = firstRunPhaseRoute<String>(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.pop(context, 'done'),
                      child: const Text('Finish'),
                    ),
                  ),
                );
                result = await Navigator.of(context).push(route);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(route.fullscreenDialog, isTrue);
    expect(route.transitionDuration, Duration.zero);
    expect(route.reverseTransitionDuration, Duration.zero);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(result, 'done');
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'progress paint has fixed bounds during forward and back motion',
    (tester) async {
      Widget host(int step, {bool reduced = false}) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 350,
              child: FirstRunHeader(
                language: 'de',
                step: step,
                total: 6,
                reduceMotion: reduced,
              ),
            ),
          ),
        ),
      );
      final segment = find.byKey(const ValueKey('first-run-progress-fill-1'));
      await tester.pumpWidget(host(1, reduced: true));
      await tester.pumpAndSettle();
      final rect = tester.getRect(segment);
      await tester.pumpWidget(host(2));
      for (final ms in [0, 16, 60, 120, 120]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(tester.getRect(segment), rect);
      }
      await tester.pumpWidget(host(1));
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getRect(segment), rect);
      await tester.pumpWidget(host(1, reduced: true));
      await tester.pumpAndSettle();
      expect(tester.getRect(segment), rect);
      expect(tester.takeException(), isNull);
    },
  );
}
