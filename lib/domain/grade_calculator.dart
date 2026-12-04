import 'school_models.dart';

/// Pure school-grade calculation functions. No persistence or UI dependency.
abstract final class GradeCalculator {
  /// Retained for compatibility with the v0.5.0 repository tests and legacy
  /// historical estimates. NOT the school's official grading algorithm.
  static double? weightedAverage(Iterable<JStudiosGrade> grades) {
    var sum = 0;
    var weights = 0;
    for (final grade in grades) {
      sum += grade.gradeTenths * grade.weight;
      weights += grade.weight;
    }
    return weights == 0 ? null : sum / weights / 10;
  }

  /// A non-binding estimate from *performance grades* only. Written work and
  /// a complete 'sonstige Leistungsnote' each count equally. Individual oral
  /// components are kept as history but are not treated as complete grades.
  static double? provisionalAverage(Iterable<JStudiosGrade> grades) {
    final performance = grades.where(
      (g) => g.kind == 'written' || g.kind == 'other',
    );
    if (performance.isEmpty) return null;
    final tenths = performance.fold<int>(0, (s, g) => s + g.gradeTenths);
    return tenths / performance.length / 10;
  }

  /// Percentage ranges taken from FLB performance assessment concept, p. 2.
  /// Returns the grade in tenths, e.g. 93% -> 1.3 -> 13.
  static int fromPercent(int percent) {
    if (percent < 0 || percent > 100) {
      throw ArgumentError('Prozentwert muss zwischen 0 und 100 liegen.');
    }
    if (percent >= 94) return 10;
    if (percent >= 90) return 13;
    if (percent >= 86) return 17;
    if (percent >= 79) return 20;
    if (percent >= 75) return 23;
    if (percent >= 71) return 27;
    if (percent >= 64) return 30;
    if (percent >= 60) return 33;
    if (percent >= 56) return 37;
    if (percent >= 49) return 40;
    if (percent >= 45) return 43;
    if (percent >= 41) return 47;
    if (percent >= 34) return 50;
    if (percent >= 30) return 53;
    return 60;
  }

  static double? officialAverage(
    Iterable<JStudiosSubject> subjects,
    Iterable<JStudiosReportGrade> reportGrades,
  ) {
    final includedIds = <int>{
      for (final subject in subjects)
        if (subject.countsForReportAverage) subject.id,
    };
    final relevant = reportGrades.where(
      (grade) => includedIds.contains(grade.subjectId),
    );
    if (relevant.isEmpty) return null;
    return relevant.fold<int>(0, (sum, entry) => sum + entry.grade) /
        relevant.length;
  }
}
