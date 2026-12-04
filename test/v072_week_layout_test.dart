import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/week_grid.dart';
import 'package:schul_manager_2/shared/design/glass_panel.dart';

void main() {
  JStudiosV070Slot slot(String id, int from, int until, int? subject) =>
      JStudiosV070Slot(
        id: id,
        startMinute: from,
        endMinute: until,
        subjectId: subject,
      );

  test('ISO 8601 crossing from KW 53 to KW 1 is exact', () {
    expect(JStudiosV072IsoWeek.of(DateTime(2026, 12, 28)), (2026, 53));
    expect(JStudiosV072IsoWeek.of(DateTime(2027, 1, 1)), (2026, 53));
    expect(JStudiosV072IsoWeek.of(DateTime(2027, 1, 4)), (2027, 1));
    expect(
      JStudiosV072IsoWeek.monday(DateTime(2027, 1, 1)),
      DateTime(2026, 12, 28),
    );
  });

  test('10/20/30 minute shared pauses have visible aligned intervals', () {
    final scale = JStudiosV072TimeScale(
      start: 470,
      end: 950,
      pixelsPerMinute: 1,
      breaks: const [
        JStudiosV071CommonBreak(515, 525),
        JStudiosV071CommonBreak(615, 635),
        JStudiosV071CommonBreak(740, 770),
      ],
    );
    expect(scale.position(525) - scale.position(515), 23);
    expect(scale.position(635) - scale.position(615), 23);
    expect(scale.position(770) - scale.position(740), 30);
    expect(scale.position(740), greaterThan(scale.position(635)));
  });

  testWidgets('full Fold width fits Monday through Friday, no x-axis scroll', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(755, 920);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final days = [for (var i = 0; i < 5; i++) DateTime(2026, 11, 2 + i)];
    final slots = [
      for (var i = 0; i < 5; i++)
        [
          slot('first-$i', 470, 515, 1),
          slot('second-$i', 525, 570, 2),
          slot('third-$i', 590, 635, 2),
          slot('fourth-$i', 665, 710, 3),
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
            subjectDetails: (_) => 'A102',
            colorFor: (_) => const Color(0xFF9DC4FF),
            onChooseDay: (_) {},
            onAdd: (_) {},
            onEdit: (_, _) {},
            onTapLesson: (_, _) {},
            onQuickAbsence: (_, _) {},
            clock: (minute) =>
                '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}',
            unassignedLabel: 'Fach zuweisen',
            breakLabel: 'Pause',
            timeLabel: 'Zeit',
            editLabel: 'Bearbeiten',
          ),
        ),
      ),
    );
    await tester.pump();
    final canvas = tester.getRect(
      find.byKey(const ValueKey('v072-week-canvas')),
    );
    expect(canvas.left, greaterThanOrEqualTo(0));
    expect(canvas.right, lessThanOrEqualTo(755));
    for (var index = 1; index <= 5; index++) {
      expect(find.byKey(ValueKey('v071-day-$index')), findsOneWidget);
    }
    expect(find.text('Pause · 10 min'), findsOneWidget);
    expect(find.text('Pause · 20 min'), findsOneWidget);
    expect(find.text('Pause · 30 min'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('mockup week cluster advances over a year boundary', (
    tester,
  ) async {
    final date = ValueNotifier(DateTime(2026, 12, 28));
    addTearDown(date.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: const [Locale('de'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: ValueListenableBuilder<DateTime>(
            valueListenable: date,
            builder: (context, day, _) => JStudiosV072WeekNavigation(
              day: day,
              onPrevious: () =>
                  date.value = day.subtract(const Duration(days: 7)),
              onNext: () => date.value = day.add(const Duration(days: 7)),
              onPickDate: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('KW 53'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v072-week-next')));
    await tester.pump();
    expect(find.text('KW 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
