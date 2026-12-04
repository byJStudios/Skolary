import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/widgets/subject_picker.dart';

void main() {
  testWidgets(
    'subject picker supports explicit empty subject without editing',
    (tester) async {
      JStudiosV075SubjectSelection? choice;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () async {
                    choice = await JStudiosV075SubjectPicker.show(
                      ctx,
                      subjects: const [],
                      allowUnassigned: true,
                    );
                  },
                  child: const Text('Fach öffnen'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Fach öffnen'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('v075-rc3-subject-search')),
        findsOneWidget,
      );
      await tester.tap(find.text('Fach zuweisen (leer)'));
      await tester.pumpAndSettle();
      expect(choice, isNotNull);
      expect(choice!.id, isNull);
    },
  );
}
