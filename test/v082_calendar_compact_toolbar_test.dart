import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/timetable/calendar_compact_week_toolbar.dart';

void main() {
  testWidgets('compact toolbar displays week and delegates all seven actions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final actions = <String>[];
    const labels = {
      'previousWeek': 'Previous week',
      'nextWeek': 'Next week',
      'chooseDate': 'Choose date',
      'timetable': 'Timetable',
      'today': 'Today',
      'shortDayView': 'Day',
      'templates': 'Templates',
      'recordAbsence': 'Record absence',
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CalendarCompactWeekToolbar(
            weekLabel: '02.11.2026 – 06.11.2026',
            translate: (key) => labels[key]!,
            onPreviousWeek: () => actions.add('previous'),
            onNextWeek: () => actions.add('next'),
            onChooseDate: () => actions.add('date'),
            onToday: () => actions.add('today'),
            onDayView: () => actions.add('day'),
            onTemplates: () => actions.add('templates'),
            onRecordAbsence: () => actions.add('absence'),
          ),
        ),
      ),
    );
    expect(find.text('Timetable'), findsOneWidget);
    expect(find.text('02.11.2026 – 06.11.2026'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v075-rc3-previous-week')));
    await tester.tap(find.byTooltip('Next week'));
    await tester.tap(find.byTooltip('Choose date'));
    await tester.tap(find.text('Today'));
    await tester.tap(find.text('Day'));
    await tester.tap(find.byTooltip('Templates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Templates'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Templates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record absence'));
    await tester.pumpAndSettle();
    expect(actions, [
      'previous',
      'next',
      'date',
      'today',
      'day',
      'templates',
      'absence',
    ]);
    expect(tester.takeException(), isNull);
  });
}
