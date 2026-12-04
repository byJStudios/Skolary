import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/legal_acceptance.dart';
import 'package:schul_manager_2/features/onboarding/legal_exit_export_dialog.dart';

void main() {
  for (final lang in LegalAcceptanceController.languages) {
    testWidgets('explicit read and save are separate in $lang', (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var creates = 0, saves = 0;
      final data = Uint8List.fromList([1, 2, 3]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LegalExitExportDialog(
              language: lang,
              sessionActive: () => true,
              create: () async {
                creates++;
                return data;
              },
              save: (bytes) async {
                expect(bytes, data);
                saves++;
                return true;
              },
            ),
          ),
        ),
      );
      expect(creates, 0);
      expect(find.byKey(const ValueKey('legal-exit-save')), findsNothing);
      final create = find.byKey(const ValueKey('legal-exit-create'));
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(creates, 1);
      expect(saves, 0);
      final save = find.byKey(const ValueKey('legal-exit-save'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('revoked session cannot save prepared data', (tester) async {
    var active = true, saves = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LegalExitExportDialog(
            language: 'de',
            sessionActive: () => active,
            create: () async => Uint8List(3),
            save: (_) async {
              saves++;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('legal-exit-create')));
    await tester.pumpAndSettle();
    active = false;
    await tester.tap(find.byKey(const ValueKey('legal-exit-save')));
    await tester.pumpAndSettle();
    expect(saves, 0);
  });
}
