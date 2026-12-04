// Pure, deterministic school-timetable and minute accounting primitives.
// No persistence, no clock dependency and no Flutter imports. This is the
// v0.7.0 calendar's domain foundation and can be tested independently.

class JStudiosV065TimeRange {
  const JStudiosV065TimeRange(this.startMinute, this.endMinute)
    : assert(startMinute >= 0),
      assert(endMinute <= 1440),
      assert(startMinute < endMinute);

  final int startMinute;
  final int endMinute;
  int get duration => endMinute - startMinute;

  int overlap(JStudiosV065TimeRange other) {
    final start = startMinute > other.startMinute
        ? startMinute
        : other.startMinute;
    final end = endMinute < other.endMinute ? endMinute : other.endMinute;
    return end > start ? end - start : 0;
  }

  static int parseClock(String value) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(value.trim());
    if (match == null) {
      throw FormatException('Uhrzeit im Format HH:MM erwartet');
    }
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    if (hour > 23 || minute > 59) {
      throw FormatException('Ungültige Uhrzeit');
    }
    return hour * 60 + minute;
  }

  static String asClock(int total) {
    if (total < 0 || total >= 1440) {
      throw RangeError.range(total, 0, 1439);
    }
    final hours = total ~/ 60;
    final minutes = total % 60;
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }
}

class JStudiosV065Lesson {
  const JStudiosV065Lesson({
    required this.number,
    required this.time,
    required this.subjectId,
    required this.subjectName,
    this.colorArgb = 0xFF69849C,
  });

  final int number;
  final JStudiosV065TimeRange time;
  final String subjectId;
  final String subjectName;
  final int colorArgb;

  JStudiosV065Lesson copyWith({
    String? subjectId,
    String? subjectName,
    int? colorArgb,
  }) => JStudiosV065Lesson(
    number: number,
    time: time,
    subjectId: subjectId ?? this.subjectId,
    subjectName: subjectName ?? this.subjectName,
    colorArgb: colorArgb ?? this.colorArgb,
  );
}

/// The photographed Untis times, used ONLY as an editable seed template.
class JStudiosV065SchoolBell {
  const JStudiosV065SchoolBell._();

  static const lessons = <JStudiosV065TimeRange>[
    JStudiosV065TimeRange(7 * 60 + 50, 8 * 60 + 35),
    JStudiosV065TimeRange(8 * 60 + 35, 9 * 60 + 20),
    JStudiosV065TimeRange(9 * 60 + 40, 10 * 60 + 25),
    JStudiosV065TimeRange(10 * 60 + 25, 11 * 60 + 10),
    JStudiosV065TimeRange(11 * 60 + 40, 12 * 60 + 25),
    JStudiosV065TimeRange(12 * 60 + 25, 13 * 60 + 10),
    JStudiosV065TimeRange(13 * 60 + 20, 14 * 60 + 5),
    JStudiosV065TimeRange(14 * 60 + 5, 14 * 60 + 50),
  ];

  static const breaks = <JStudiosV065TimeRange>[
    JStudiosV065TimeRange(9 * 60 + 20, 9 * 60 + 40),
    JStudiosV065TimeRange(11 * 60 + 10, 11 * 60 + 40),
    JStudiosV065TimeRange(13 * 60 + 10, 13 * 60 + 20),
  ];
}

/// Weekly recurrence plus immutable overrides for individual dates.
/// Missing date entries fall back to the weekly template.
class JStudiosV065Timetable {
  JStudiosV065Timetable({
    required Map<int, List<JStudiosV065Lesson>> standardWeek,
    Map<DateTime, List<JStudiosV065Lesson>>? dateOverrides,
  }) : _standardWeek = {
         for (final entry in standardWeek.entries)
           entry.key: List.unmodifiable(entry.value),
       },
       _overrides = {
         for (final entry in (dateOverrides ?? const {}).entries)
           _day(entry.key): List.unmodifiable(entry.value),
       };

  final Map<int, List<JStudiosV065Lesson>> _standardWeek;
  final Map<DateTime, List<JStudiosV065Lesson>> _overrides;

  static DateTime _day(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  List<JStudiosV065Lesson> lessonsOn(DateTime date) =>
      _overrides[_day(date)] ??
      _standardWeek[date.weekday] ??
      const <JStudiosV065Lesson>[];

  JStudiosV065Timetable withDateOverride(
    DateTime date,
    List<JStudiosV065Lesson> lessons,
  ) => JStudiosV065Timetable(
    standardWeek: _standardWeek,
    dateOverrides: {..._overrides, _day(date): lessons},
  );

  JStudiosV065Timetable withoutDateOverride(DateTime date) {
    final copy = {..._overrides};
    copy.remove(_day(date));
    return JStudiosV065Timetable(
      standardWeek: _standardWeek,
      dateOverrides: copy,
    );
  }
}

class JStudiosV065AbsenceSelection {
  const JStudiosV065AbsenceSelection({required this.date, required this.time});

  final DateTime date;
  final JStudiosV065TimeRange time;
}

class JStudiosV065AttendanceCalculation {
  const JStudiosV065AttendanceCalculation({
    required this.elapsedMinutes,
    required this.missedLessonMinutes,
    required this.outsideLessonMinutes,
  });

  final int elapsedMinutes;
  final int missedLessonMinutes;
  final int outsideLessonMinutes;
  double get schoolPeriods => missedLessonMinutes / 45;
  bool get containsOutOfLessonTime => outsideLessonMinutes > 0;
}

/// Counts only the intersection with scheduled lessons. Overlapping ranges
/// are unioned before calculating, so duplicate entries do not inflate hours.
class JStudiosV065AttendanceMath {
  const JStudiosV065AttendanceMath._();

  static JStudiosV065AttendanceCalculation calculate(
    Iterable<JStudiosV065TimeRange> selections,
    Iterable<JStudiosV065Lesson> scheduled,
  ) {
    final selected = _union(selections);
    final lessonTimes = _union(scheduled.map((lesson) => lesson.time));
    final elapsed = selected.fold<int>(0, (sum, range) => sum + range.duration);
    var missed = 0;
    for (final selection in selected) {
      for (final lesson in lessonTimes) {
        missed += selection.overlap(lesson);
      }
    }
    return JStudiosV065AttendanceCalculation(
      elapsedMinutes: elapsed,
      missedLessonMinutes: missed,
      outsideLessonMinutes: elapsed - missed,
    );
  }

  static List<JStudiosV065TimeRange> _union(
    Iterable<JStudiosV065TimeRange> ranges,
  ) {
    final sorted = ranges.toList()
      ..sort((left, right) => left.startMinute.compareTo(right.startMinute));
    if (sorted.isEmpty) {
      return const [];
    }
    final result = <JStudiosV065TimeRange>[];
    var start = sorted.first.startMinute;
    var end = sorted.first.endMinute;
    for (final range in sorted.skip(1)) {
      if (range.startMinute <= end) {
        if (range.endMinute > end) {
          end = range.endMinute;
        }
      } else {
        result.add(JStudiosV065TimeRange(start, end));
        start = range.startMinute;
        end = range.endMinute;
      }
    }
    result.add(JStudiosV065TimeRange(start, end));
    return result;
  }
}
