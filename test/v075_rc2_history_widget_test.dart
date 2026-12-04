import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/domain/timetable_core.dart';
import 'package:schul_manager_2/features/attendance/absence_history.dart';

void main() {
  testWidgets(
    'history combines several records into one daily card and filters',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final date = DateTime(2026, 11, 10);
      JStudiosV070TimedAbsence event(int start, int end, String status) =>
          JStudiosV070TimedAbsence(
            id: '$status-$start',
            day: date,
            fromMinute: start,
            toMinute: end,
            covered: [JStudiosV065TimeRange(start, end)],
            kind: 'absence',
            status: status,
            semester: '12.1',
            note: '',
          );
      final legacy = JStudiosAttendance(
        id: 10,
        day: date,
        lessons: 1,
        kind: 'absence',
        status: 'pending',
        semester: '12.1',
        note: '',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV075AbsenceHistory(
              timed: [event(470, 560, 'excused'), event(700, 720, 'pending')],
              legacy: [legacy],
              semester: '12.1',
              language: 'de',
              translate: (status) => status,
              onSelectTimed: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('v075-history-day-10.11.2026')),
        findsOneWidget,
      );
      expect(find.textContaining('155 min'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey('v075-history-filter-pending')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('65 min'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
