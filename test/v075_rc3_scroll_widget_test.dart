import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/week_grid.dart';

void main() {
  testWidgets('week grid follows the parent scroll instead of trapping drags', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 690);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final monday = DateTime(2026, 11, 9);
    final hours = [
      JStudiosV070Slot(
        id: '1',
        startMinute: 470,
        endMinute: 560,
        subjectId: 1,
        teacher: 'Schmidt',
        room: 'B104',
      ),
      JStudiosV070Slot(
        id: '2',
        startMinute: 580,
        endMinute: 670,
        subjectId: 1,
        teacher: 'Schmidt',
        room: 'B104',
      ),
      JStudiosV070Slot(
        id: '3',
        startMinute: 700,
        endMinute: 790,
        subjectId: 1,
        teacher: 'Schmidt',
        room: 'B104',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            children: [
              const SizedBox(height: 250, child: Text('Steuerung')),
              JStudiosV071WeekGrid(
                scrollWithParent: true,
                compactMode: true,
                days: [
                  for (var i = 0; i < 5; i++) monday.add(Duration(days: i)),
                ],
                slots: [for (var i = 0; i < 5; i++) hours],
                selectedDay: monday,
                subjectName: (_) => 'BWR',
                subjectShort: (_) => 'BWR',
                teacherShort: (_) => 'SCHM',
                subjectDetails: (_) => 'Schmidt · B104',
                colorFor: (_) => Colors.blue,
                onChooseDay: (_) {},
                onAdd: (_) {},
                onEdit: (_, _) {},
                onTapLesson: (_, _) {},
                onQuickAbsence: (_, _) {},
                clock: (m) =>
                    '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}',
                unassignedLabel: 'Fach zuweisen',
                breakLabel: 'Pause',
                timeLabel: 'Zeit',
                editLabel: 'Bearbeiten',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final originalOffset = controller.offset;
    await tester.drag(
      find.byKey(const ValueKey('v072-week-canvas')),
      const Offset(0, -240),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(originalOffset));
    expect(tester.takeException(), isNull);
  });
}
