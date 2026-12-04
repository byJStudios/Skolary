/// Display notation for legacy decimal-only grades. The original input text
/// is not in the v0.5 database; this recovers conventional German +/- notation
/// without changing the stored numeric value used for averages.
class JStudiosV074GradeNotation {
  const JStudiosV074GradeNotation._();
  static String label(double value) {
    final tenths = (value * 10).round();
    final whole = tenths ~/ 10;
    final fraction = tenths % 10;
    if (fraction == 0) {
      return '$whole';
    }
    if (fraction == 3) {
      return '$whole−';
    }
    if (fraction == 7 && whole < 6) {
      return '${whole + 1}+';
    }
    return value.toStringAsFixed(1).replaceAll('.', ',');
  }
}
