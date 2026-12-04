import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/legacy_grade_notation.dart';

void main() {
  test('legacy numeric grades display familiar German school notation', () {
    expect(JStudiosV074GradeNotation.label(1.0), '1');
    expect(JStudiosV074GradeNotation.label(1.7), '2+');
    expect(JStudiosV074GradeNotation.label(2.3), '2−');
    expect(JStudiosV074GradeNotation.label(3.0), '3');
    expect(JStudiosV074GradeNotation.label(3.5), '3,5');
  });
}
