/// Deutsche Schulnoten und Tendenznoten nach dem Leistungsbewertungskonzept.
/// Rueckgabewert: Note in Zehnteln (17 = 1,7).
/// Diese Funktion veraendert keine gespeicherten Daten.
class JStudiosGradeNotation {
  const JStudiosGradeNotation._();

  static const Map<String, int> _tendencies = <String, int>{
    '1': 10,
    '1-': 13,
    '2+': 17,
    '2': 20,
    '2-': 23,
    '3+': 27,
    '3': 30,
    '3-': 33,
    '4+': 37,
    '4': 40,
    '4-': 43,
    '5+': 47,
    '5': 50,
    '5-': 53,
    '6': 60,
  };

  /// Nearest defined tendency. Midpoints go to the higher numeric grade.
  static String written(double average) {
    final entries = _tendencies.entries.toList();
    for (var i = 1; i < entries.length; i++) {
      if (average < (entries[i - 1].value + entries[i].value) / 20) {
        return entries[i - 1].key.replaceAll('-', '−');
      }
    }
    return entries.last.key;
  }

  static int? parseTenths(String input) {
    final text = input
        .trim()
        .replaceAll(' ', '')
        .replaceAll('−', '-')
        .replaceAll('–', '-');
    if (text.isEmpty) return null;
    final tendency = _tendencies[text];
    if (tendency != null) return tendency;

    final numeric = double.tryParse(text.replaceAll(',', '.'));
    if (numeric == null || !numeric.isFinite || numeric < 1 || numeric > 6) {
      return null;
    }
    final tenths = (numeric * 10).round();
    if ((numeric * 10 - tenths).abs() > 0.00001) return null;
    return tenths;
  }
}
