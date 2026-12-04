import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/domain/timetable_core.dart';
import 'package:schul_manager_2/features/attendance/absence_overlay.dart';

void main() {
  final day = DateTime(2026, 11, 10);
  JStudiosV070TimedAbsence event(
    int start,
    int end,
    String status, {
    DateTime? date,
  }) => JStudiosV070TimedAbsence(
    id: '$status-$start',
    day: date ?? day,
    fromMinute: start,
    toMinute: end,
    covered: [JStudiosV065TimeRange(start, end)],
    kind: 'absence',
    status: status,
    semester: '12.1',
    note: '',
  );

  test('20 of 90 missing minutes mark exactly 20 of 90', () {
    final segments = JStudiosV075AbsenceGeometry.calculate(day, 470, 560, [
      event(490, 510, 'excused'),
    ]);
    expect(segments, hasLength(1));
    expect(segments.single.from, 490);
    expect(segments.single.to, 510);
    expect(segments.single.duration, 20);
  });

  test('wrong weekday and out-of-range minutes never mark lessons', () {
    final segments = JStudiosV075AbsenceGeometry.calculate(day, 470, 515, [
      event(470, 500, 'unexcused', date: day.add(const Duration(days: 1))),
      event(515, 560, 'unexcused'),
    ]);
    expect(segments, isEmpty);
  });

  test('overlapping status prioritizes unexcused without double counting', () {
    final segments = JStudiosV075AbsenceGeometry.calculate(day, 470, 560, [
      event(470, 515, 'excused'),
      event(500, 525, 'unexcused'),
      event(520, 530, 'pending'),
    ]);
    expect(segments.map((s) => s.duration).reduce((a, b) => a + b), 60);
    expect(segments.map((s) => s.status), ['excused', 'unexcused', 'pending']);
  });
}
