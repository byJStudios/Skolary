import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/grade_notation.dart';

void main() {
  test('Tendenznoten nach dem Leistungsbewertungskonzept', () {
    const expected = <String, int>{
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
    for (final entry in expected.entries) {
      expect(
        JStudiosGradeNotation.parseTenths(entry.key),
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('Komma, Punkt und Leerzeichen bleiben moeglich', () {
    expect(JStudiosGradeNotation.parseTenths('2,3'), 23);
    expect(JStudiosGradeNotation.parseTenths(' 2+ '), 17);
    expect(JStudiosGradeNotation.parseTenths('2.0'), 20);
    expect(JStudiosGradeNotation.parseTenths('3−'), 33);
    expect(JStudiosGradeNotation.parseTenths('4–'), 43);
  });

  test('Ungueltige Zeichen und Noten werden abgewiesen', () {
    for (final input in <String>[
      '',
      '1+',
      '6-',
      '0',
      '7',
      '2,35',
      'abc',
      'NaN',
      '2++',
      '100%',
    ]) {
      expect(JStudiosGradeNotation.parseTenths(input), isNull, reason: input);
    }
  });
}
