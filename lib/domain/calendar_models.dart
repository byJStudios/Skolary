import 'timetable_core.dart';

class JStudiosV070Slot {
  const JStudiosV070Slot({
    required this.id,
    required this.startMinute,
    required this.endMinute,
    this.subjectId,
    this.room = '',
    this.teacher = '',
    this.note = '',
  });

  final String id;
  final int startMinute;
  final int endMinute;
  final int? subjectId;
  final String room;
  final String teacher;
  final String note;
  bool get isAssigned => subjectId != null;
  JStudiosV065TimeRange get range =>
      JStudiosV065TimeRange(startMinute, endMinute);

  JStudiosV070Slot copyWith({
    int? startMinute,
    int? endMinute,
    int? subjectId,
    bool clearSubject = false,
    String? room,
    String? teacher,
    String? note,
  }) => JStudiosV070Slot(
    id: id,
    startMinute: startMinute ?? this.startMinute,
    endMinute: endMinute ?? this.endMinute,
    subjectId: clearSubject ? null : (subjectId ?? this.subjectId),
    room: room ?? this.room,
    teacher: teacher ?? this.teacher,
    note: note ?? this.note,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'start': startMinute,
    'end': endMinute,
    'subject': subjectId,
    'room': room,
    'teacher': teacher,
    'note': note,
  };

  factory JStudiosV070Slot.fromJson(Map<String, dynamic> json) =>
      JStudiosV070Slot(
        id: json['id'] as String,
        startMinute: json['start'] as int,
        endMinute: json['end'] as int,
        subjectId: json['subject'] as int?,
        room: json['room'] as String? ?? '',
        teacher: json['teacher'] as String? ?? '',
        note: json['note'] as String? ?? '',
      );
}

class JStudiosV070Template {
  const JStudiosV070Template({
    required this.id,
    required this.name,
    required this.isActive,
  });
  final String id;
  final String name;
  final bool isActive;
}

class JStudiosV070TimedAbsence {
  const JStudiosV070TimedAbsence({
    required this.id,
    required this.day,
    required this.fromMinute,
    required this.toMinute,
    required this.covered,
    required this.kind,
    required this.status,
    required this.semester,
    required this.note,
  });
  final String id;
  final DateTime day;
  final int fromMinute;
  final int toMinute;
  final List<JStudiosV065TimeRange> covered;
  final String kind;
  final String status;
  final String semester;
  final String note;
  int get netMinutes => covered.fold<int>(0, (a, b) => a + b.duration);
}

class JStudiosV070MinuteTotals {
  const JStudiosV070MinuteTotals({
    this.totalMinutes = 0,
    this.pendingMinutes = 0,
    this.excusedMinutes = 0,
    this.unexcusedMinutes = 0,
    this.pendingCases = 0,
  });
  final int totalMinutes;
  final int pendingMinutes;
  final int excusedMinutes;
  final int unexcusedMinutes;
  final int pendingCases;
}

class JStudiosV074Assessment {
  const JStudiosV074Assessment({
    required this.id,
    required this.day,
    required this.fromMinute,
    required this.toMinute,
    required this.subjectId,
    required this.kind,
    required this.title,
    required this.notes,
    required this.semester,
  });
  final String id;
  final DateTime day;
  final int fromMinute;
  final int toMinute;
  final int subjectId;
  final String kind; // 'exam' (Klassenarbeit) or 'test'
  final String title;
  final String notes;
  final String semester;

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
  bool matches(DateTime d, JStudiosV070Slot slot) =>
      day.year == d.year &&
      day.month == d.month &&
      day.day == d.day &&
      subjectId == slot.subjectId &&
      fromMinute < slot.endMinute &&
      toMinute > slot.startMinute;
  factory JStudiosV074Assessment.fromRow(Map<String, Object?> row) =>
      JStudiosV074Assessment(
        id: row['id'] as String,
        day: DateTime.parse(row['day'] as String),
        fromMinute: row['from_minute'] as int,
        toMinute: row['to_minute'] as int,
        subjectId: row['subject_id'] as int,
        kind: row['kind'] as String,
        title: row['title'] as String,
        notes: row['notes'] as String,
        semester: row['semester'] as String,
      );
  Map<String, Object?> toRow() => {
    'id': id,
    'day': _iso(day),
    'from_minute': fromMinute,
    'to_minute': toMinute,
    'subject_id': subjectId,
    'kind': kind,
    'title': title,
    'notes': notes,
    'semester': semester,
    'created_at': DateTime.now().toUtc().toIso8601String(),
  };
}
