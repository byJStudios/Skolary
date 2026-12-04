import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/attendance/absence_history.dart';

void main() {
  test('multiple legacy records on same day are grouped together', () {
    JStudiosAttendance record(int id, DateTime day, int lessons) =>
        JStudiosAttendance(
          id: id,
          day: day,
          lessons: lessons,
          status: 'pending',
          kind: 'absence',
          semester: '12.1',
          note: '',
        );
    final result = JStudiosV075HistoryGrouping.group(
      timed: [],
      legacy: [
        record(1, DateTime(2026, 11, 10), 2),
        record(2, DateTime(2026, 11, 10), 1),
        record(3, DateTime(2026, 11, 9), 1),
      ],
    );
    expect(result, hasLength(2));
    expect(result.first.minutes, 135);
    expect(result.first.legacy, hasLength(2));
    expect(result.last.minutes, 45);
  });
}
