import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/shared/widgets/skolary_wordmark.dart';
import 'package:schul_manager_2/shared/widgets/skolary_wordmark_geometry.dart';

void main() {
  test('website keyframes and idle cursor match original renderer', () {
    expect(skolaryWebsitePaths.length, 10);
    expect(SkolaryWordmarkPhase.at(0, 0).typed, 0);
    expect(SkolaryWordmarkPhase.at(0, 0).cursorVisible, false);
    expect(SkolaryWordmarkPhase.at(1400, 0).cursorVisible, true);
    expect(SkolaryWordmarkPhase.at(1900, 0).cursorVisible, false);
    expect(SkolaryWordmarkPhase.at(2600, 0).typed, 1);
    expect(SkolaryWordmarkPhase.at(3359, 0).creditVisible, false);
    expect(SkolaryWordmarkPhase.at(3360, 499).typed, 7);
    expect(SkolaryWordmarkPhase.at(3360, 499).cursorVisible, true);
    expect(SkolaryWordmarkPhase.at(3360, 500).cursorVisible, false);
    expect(SkolaryWordmarkPhase.at(0, 500, reduced: true).creditVisible, true);
    expect(SkolaryWordmarkPhase.nextTick(3360, 499), 1);
    expect(SkolaryWordmarkPhase.at(3360, 0).creditOpacity, 0);
    expect(
      SkolaryWordmarkPhase.at(3560, 0).creditOpacity,
      inExclusiveRange(0, 1),
    );
    expect(SkolaryWordmarkPhase.at(3760, 0).creditOpacity, 1);
    expect(SkolaryWordmarkPhase.at(0, 0, reduced: true).creditOpacity, 1);
  });

  test('one session does not replay after completion or reduced motion', () {
    final session = SkolaryWordmarkSession();
    final now = DateTime(2026, 11, 30);
    expect(session.elapsed(now, reduced: false), 0);
    expect(
      session.elapsed(now.add(const Duration(seconds: 5)), reduced: false),
      SkolaryWordmarkPhase.creditFinish,
    );
    expect(
      session.elapsed(now.add(const Duration(seconds: 6)), reduced: false),
      SkolaryWordmarkPhase.creditFinish,
    );
  });

  testWidgets('wordmark fits narrow header and disposes scheduled timer', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: SizedBox(width: 92, child: SkolaryWordmark())),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
