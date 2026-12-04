import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/school/report_grade_picker.dart';

void main() {
  testWidgets('official grade picker uses six compact numeric options', (
    tester,
  ) async {
    int? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selection = await JStudiosV075ReportGradePicker.show(
                  context,
                  subject: 'BWR',
                  semester: '12.1',
                  gradeLabel: 'Offizielle Zeugnisnote',
                  cancelLabel: 'Abbrechen',
                  current: 2,
                );
              },
              child: const Text('Öffnen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Öffnen'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rc4v3-report-grade-grid')),
      findsOneWidget,
    );
    for (var number = 1; number <= 6; number++) {
      expect(find.text('$number'), findsOneWidget);
    }
    await tester.tap(find.text('5'));
    await tester.pumpAndSettle();
    expect(selection, 5);
  });
}
