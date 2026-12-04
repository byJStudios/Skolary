import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/timetable_core.dart';

void main() {
  final lessons = List.generate(
    8,
    (index) => JStudiosV065Lesson(
      number: index + 1,
      time: JStudiosV065SchoolBell.lessons[index],
      subjectId: 's${index + 1}',
      subjectName: 'Fach ${index + 1}',
    ),
  );

  test('8 school lessons plus three breaks', () {
    expect(lessons.length, 8);
    expect(lessons.every((lesson) => lesson.time.duration == 45), true);
    expect(
      JStudiosV065SchoolBell.breaks.fold<int>(
        0,
        (sum, interval) => sum + interval.duration,
      ),
      60,
    );
  });

  test('09:15-09:50 counts 15 minutes, not the 20-minute break', () {
    final actual = JStudiosV065AttendanceMath.calculate([
      JStudiosV065TimeRange(9 * 60 + 15, 9 * 60 + 50),
    ], lessons);
    expect(actual.elapsedMinutes, 35);
    expect(actual.missedLessonMinutes, 15);
    expect(actual.outsideLessonMinutes, 20);
    expect(actual.schoolPeriods, closeTo(1 / 3, 0.00001));
  });

  test('entire 07:50-14:50 school day counts 360 minutes', () {
    final actual = JStudiosV065AttendanceMath.calculate([
      JStudiosV065TimeRange(470, 890),
    ], lessons);
    expect(actual.elapsedMinutes, 420);
    expect(actual.missedLessonMinutes, 360);
    expect(actual.outsideLessonMinutes, 60);
    expect(actual.schoolPeriods, 8);
  });

  test('duplicate and overlapping input is counted only once', () {
    final actual = JStudiosV065AttendanceMath.calculate([
      const JStudiosV065TimeRange(470, 515),
      const JStudiosV065TimeRange(495, 530),
      const JStudiosV065TimeRange(470, 515),
    ], lessons);
    expect(actual.missedLessonMinutes, 60);
  });

  test('no lessons scheduled means zero missed minutes', () {
    final actual = JStudiosV065AttendanceMath.calculate([
      const JStudiosV065TimeRange(470, 520),
    ], []);
    expect(actual.missedLessonMinutes, 0);
    expect(actual.outsideLessonMinutes, 50);
  });

  test('weekly overrides modify one date, not other Mondays', () {
    final normal = JStudiosV065Timetable(standardWeek: {1: lessons});
    final date = DateTime(2026, 11, 9); // Monday
    final altered = normal.withDateOverride(date, []);
    expect(normal.lessonsOn(date).length, 8);
    expect(altered.lessonsOn(date), isEmpty);
    expect(altered.lessonsOn(DateTime(2026, 11, 16)).length, 8);
    expect(altered.withoutDateOverride(date).lessonsOn(date).length, 8);
  });

  test('time parser validates strict minutes', () {
    expect(JStudiosV065TimeRange.parseClock('07:50'), 470);
    expect(JStudiosV065TimeRange.asClock(470), '07:50');
    expect(
      () => JStudiosV065TimeRange.parseClock('09:60'),
      throwsFormatException,
    );
  });
}
