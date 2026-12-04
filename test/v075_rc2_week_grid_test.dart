import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/week_grid.dart';

void main() {
  for (final width in [360.0, 390.0, 430.0]) {
    testWidgets('five-day compact week fits $width dp without overflow', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final monday = DateTime(2026, 11, 9);
      final slot = JStudiosV070Slot(
        id: 'lesson-1',
        startMinute: 470,
        endMinute: 560,
        subjectId: 1,
        teacher: 'Schmidt',
        room: 'B104',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 650,
              child: JStudiosV071WeekGrid(
                compactMode: true,
                days: [
                  for (var i = 0; i < 5; i++) monday.add(Duration(days: i)),
                ],
                slots: [
                  for (var i = 0; i < 5; i++) [slot],
                ],
                selectedDay: monday,
                subjectName: (_) => 'Betriebswirtschaftslehre',
                subjectShort: (_) => 'BWR',
                teacherShort: (_) => 'SCHM',
                subjectDetails: (_) => 'Schmidt · B104',
                colorFor: (_) => Colors.deepPurple,
                onChooseDay: (_) {},
                onAdd: (_) {},
                onEdit: (_, _) {},
                onTapLesson: (_, _) {},
                onQuickAbsence: (_, _) {},
                clock: (m) =>
                    '${(m ~/ 60).toString().padLeft(2, '0')}:'
                    '${(m % 60).toString().padLeft(2, '0')}',
                unassignedLabel: 'Fach zuweisen',
                breakLabel: 'Pause',
                timeLabel: 'Zeit',
                editLabel: 'Bearbeiten',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v072-week-canvas')), findsOneWidget);
      expect(find.text('BWR'), findsNWidgets(5));
      expect(tester.takeException(), isNull);
    });
  }
}
