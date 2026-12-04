import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/week_grid.dart';

void main() {
  JStudiosV070Slot lesson(String id, int start, int end, {int? subject}) =>
      JStudiosV070Slot(
        id: id,
        startMinute: start,
        endMinute: end,
        subjectId: subject,
      );

  test('common pause spans all five days when their gaps coincide', () {
    final template = [lesson('a', 470, 515), lesson('b', 535, 580)];
    final result = JStudiosV071WeekGeometry.commonBreaks([
      for (var i = 0; i < 5; i++) template,
    ]);
    expect(result.length, 1);
    expect(result.single.start, 515);
    expect(result.single.end, 535);
  });

  test('different lunch pauses are not incorrectly unified', () {
    final first = [lesson('a', 470, 515), lesson('b', 535, 580)];
    final shifted = [lesson('a', 470, 535), lesson('b', 535, 580)];
    final result = JStudiosV071WeekGeometry.commonBreaks([
      first,
      first,
      shifted,
      first,
      first,
    ]);
    expect(result, isEmpty);
  });

  test('no fictitious common pause for missing school days', () {
    final first = [lesson('a', 470, 515), lesson('b', 535, 580)];
    expect(
      JStudiosV071WeekGeometry.commonBreaks([first, first, [], first, first]),
      isEmpty,
    );
  });

  testWidgets('real week grid keeps names unbroken and renders selected day', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 850);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final days = [for (var i = 0; i < 5; i++) DateTime(2026, 11, 2 + i)];
    final slots = [
      for (var i = 0; i < 5; i++)
        [
          lesson('a-$i', 470, 515, subject: 1),
          lesson('b-$i', 535, 580, subject: 2),
        ],
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV071WeekGrid(
            days: days,
            slots: slots,
            selectedDay: days[3],
            subjectName: (id) =>
                id == 1 ? 'Wirtschaftsinformatik' : 'Mathematik',
            subjectDetails: (_) => 'B104',
            colorFor: (_) => const Color(0xFFAEC8FF),
            onChooseDay: (_) {},
            onAdd: (_) {},
            onEdit: (_, _) {},
            onTapLesson: (_, _) {},
            onQuickAbsence: (_, _) {},
            clock: (minute) => '${minute ~/ 60}:00',
            unassignedLabel: 'Fach zuweisen',
            breakLabel: 'Pause',
            editLabel: 'Bearbeiten',
            timeLabel: 'Zeit',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('v071-day-4')), findsOneWidget);
    expect(find.text('Pause · 20 min'), findsOneWidget);
    expect(find.text('Wirtschaftsinformatik'), findsNWidgets(5));
    expect(tester.takeException(), isNull);
  });
}
