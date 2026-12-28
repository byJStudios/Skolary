class JStudiosSubject {
  const JStudiosSubject({
    required this.id,
    required this.name,
    this.category = 'regular',
    this.semesters = const {},
  });

  final int id;
  final String name;
  final String category;
  static const terms = ['11.1', '11.2', '12.1', '12.2', '13.1', '13.2'];
  final Set<String> semesters;
  bool availableIn(String semester) =>
      semesters.isEmpty || semesters.contains(semester);
  static String? encodeTerms(Set<String> values) {
    if (!terms.toSet().containsAll(values)) {
      throw const FormatException('Unknown semester');
    }
    return values.isEmpty ? null : terms.where(values.contains).join(',');
  }

  static Set<String> decodeTerms(Object? raw) {
    if (raw == null) return const {};
    if (raw is! String || raw.length > 23) {
      throw const FormatException('Invalid semesters');
    }
    final values = raw.split(',').toSet();
    if (encodeTerms(values) != raw) {
      throw const FormatException('Invalid semesters');
    }
    return Set.unmodifiable(values);
  }

  bool get countsForReportAverage => category == 'regular';

  factory JStudiosSubject.fromRow(Map<String, Object?> row) => JStudiosSubject(
    id: row['id'] as int,
    name: row['name'] as String,
    semesters: decodeTerms(row['semesters']),
    category: (row['category'] as String?) ?? 'regular',
  );
}

class JStudiosGrade {
  const JStudiosGrade({
    required this.id,
    required this.subjectId,
    required this.gradeTenths,
    required this.weight,
    required this.kind,
    this.semester = 'unassigned',
    this.performedOn = '',
    this.note = '',
  });

  final int id;
  final int subjectId;
  final int gradeTenths;
  final int weight;
  final String kind;
  final String semester;
  final String performedOn;
  final String note;
  double get value => gradeTenths / 10;

  factory JStudiosGrade.fromRow(Map<String, Object?> row) => JStudiosGrade(
    id: row['id'] as int,
    subjectId: row['subject_id'] as int,
    gradeTenths: row['grade_tenths'] as int,
    weight: row['weight'] as int,
    kind: row['kind'] as String,
    semester: (row['semester'] as String?) ?? 'unassigned',
    performedOn: (row['performed_on'] as String?) ?? '',
    note: (row['note'] as String?) ?? '',
  );
}

class JStudiosReportGrade {
  const JStudiosReportGrade({
    required this.subjectId,
    required this.semester,
    required this.grade,
  });
  final int subjectId;
  final String semester;
  final int grade;

  factory JStudiosReportGrade.fromRow(Map<String, Object?> row) =>
      JStudiosReportGrade(
        subjectId: row['subject_id'] as int,
        semester: row['semester'] as String,
        grade: row['grade'] as int,
      );
}

/// One recorded absence or late arrival. Every change is a local SQLite write.
class JStudiosAttendance {
  const JStudiosAttendance({
    required this.id,
    required this.day,
    required this.lessons,
    required this.status,
    required this.kind,
    required this.semester,
    required this.note,
  });
  final int id;
  final DateTime day;
  final int lessons;
  final String status;
  final String kind;
  final String semester;
  final String note;

  factory JStudiosAttendance.fromRow(Map<String, Object?> row) =>
      JStudiosAttendance(
        id: row['id'] as int,
        day: DateTime.parse(row['day'] as String),
        lessons: row['lessons'] as int,
        status: row['status'] as String,
        kind: row['kind'] as String,
        semester: row['semester'] as String,
        note: row['note'] as String? ?? '',
      );
}
