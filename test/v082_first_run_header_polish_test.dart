import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/oobe_preferences.dart';
import 'package:schul_manager_2/core/oobe_strings.dart';
import 'package:schul_manager_2/features/onboarding/first_run_frame.dart';
import 'package:schul_manager_2/features/onboarding/oobe_guide.dart';
import 'package:schul_manager_2/shared/widgets/skolary_wordmark.dart';

void main() {
  testWidgets(
    'wide first run header reserves both columns and aligns progress to the end',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 700,
                child: FirstRunHeader(
                  language: 'en',
                  step: 1,
                  total: 6,
                  reduceMotion: true,
                ),
              ),
            ),
          ),
        ),
      );
      final header = tester.getRect(find.byType(FirstRunHeader));
      final progress = tester.getRect(
        find.byKey(const ValueKey('oobe-progress')),
      );
      expect(progress.right, header.right);
      expect(
        tester
            .widget<SkolaryWordmark>(find.byType(SkolaryWordmark))
            .reduceMotion,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final l in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
    testWidgets('skip design is distinct from closing guide in $l', (
      tester,
    ) async {
      OobeChoice? choice;
      final strings = OobeStrings(l);
      await tester.pumpWidget(
        MaterialApp(
          home: OobeGuide(
            language: l,
            setupMode: true,
            legalGate: true,
            appearanceOnly: true,
            reduceMotion: true,
            initialChoice: const OobeChoice(preset: 4),
            onAppearanceComplete: (value) => choice = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final skip = find.byKey(const ValueKey('oobe-close'));
      expect(
        find.descendant(
          of: skip,
          matching: find.text(strings(OobeMessage.skipAppearance)),
        ),
        findsOneWidget,
      );
      expect(find.text(strings(OobeMessage.skip)), findsNothing);
      expect(
        tester
            .widget<SkolaryWordmark>(find.byType(SkolaryWordmark))
            .reduceMotion,
        isTrue,
      );
      await tester.ensureVisible(skip);
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(choice, isNotNull);
      expect(choice!.preset, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
