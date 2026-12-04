import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/calendar_models.dart';
import 'package:schul_manager_2/domain/grade_calculator.dart';
import 'package:schul_manager_2/domain/school_models.dart';
import 'package:schul_manager_2/domain/timetable_provider.dart';

JStudiosGrade grade(int tenths, String kind, {int weight = 1}) => JStudiosGrade(
  id: 1,
  subjectId: 1,
  gradeTenths: tenths,
  weight: weight,
  kind: kind,
);

class FakeTimetableProvider implements TimetableProvider {
  FakeTimetableProvider(this.day, this.slot);
  final DateTime day;
  final JStudiosV070Slot slot;

  @override
  Future<List<JStudiosV070Slot>> slotsOn(DateTime date) async =>
      date == day ? [slot] : [];
}

void main() {
  test('empty or oral-only history has no performance estimate', () {
    expect(GradeCalculator.provisionalAverage([]), isNull);
    expect(GradeCalculator.provisionalAverage([grade(10, 'oral')]), isNull);
  });

  test('performance grades are equal-weighted; oral history is excluded', () {
    expect(
      GradeCalculator.provisionalAverage([
        grade(10, 'written', weight: 9),
        grade(30, 'other'),
        grade(60, 'oral'),
      ]),
      2,
    );
  });

  test('legacy weighted estimate retains the original weighting semantics', () {
    expect(
      GradeCalculator.weightedAverage([
        grade(10, 'written', weight: 3),
        grade(30, 'other'),
      ]),
      1.5,
    );
    expect(GradeCalculator.weightedAverage([]), isNull);
  });

  test('report average includes regular subjects only', () {
    const subjects = [
      JStudiosSubject(id: 1, name: 'A'),
      JStudiosSubject(id: 2, name: 'B'),
      JStudiosSubject(id: 3, name: 'C', category: 'optional'),
    ];
    const grades = [
      JStudiosReportGrade(subjectId: 1, semester: 's', grade: 1),
      JStudiosReportGrade(subjectId: 2, semester: 's', grade: 2),
      JStudiosReportGrade(subjectId: 3, semester: 's', grade: 6),
    ];
    expect(GradeCalculator.officialAverage(subjects, grades), 1.5);
    expect(GradeCalculator.officialAverage([], grades), isNull);
  });

  test('percentage conversion preserves every original threshold', () {
    const minimums = [
      94,
      90,
      86,
      79,
      75,
      71,
      64,
      60,
      56,
      49,
      45,
      41,
      34,
      30,
      0,
    ];
    const values = [10, 13, 17, 20, 23, 27, 30, 33, 37, 40, 43, 47, 50, 53, 60];
    for (var p = 0; p <= 100; p++) {
      final index = minimums.indexWhere((min) => p >= min);
      expect(GradeCalculator.fromPercent(p), values[index], reason: '$p%');
    }
    expect(() => GradeCalculator.fromPercent(-1), throwsArgumentError);
    expect(() => GradeCalculator.fromPercent(101), throwsArgumentError);
  });

  test('read-only timetable provider uses the same local slot model', () async {
    const slot = JStudiosV070Slot(
      id: 'synthetic-slot',
      startMinute: 480,
      endMinute: 525,
      subjectId: 1,
    );
    final date = DateTime(2026, 1, 5);
    final TimetableProvider provider = FakeTimetableProvider(date, slot);
    final found = (await provider.slotsOn(date)).single;
    expect(found.range.duration, 45);
    expect(JStudiosV070Slot.fromJson(found.toJson()).toJson(), slot.toJson());
    expect(await provider.slotsOn(DateTime(2026, 1, 6)), isEmpty);
  });
}
