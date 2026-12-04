import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/timetable/timetable_labels.dart';

void main() {
  test('user short labels take precedence', () {
    expect(
      JStudiosV075TimetableLabels.subject('Betriebswirtschaftslehre', 'BWR'),
      'BWR',
    );
    expect(JStudiosV075TimetableLabels.teacher('Herr Schmidt', 'SCHM'), 'SCHM');
  });
  test('short labels have safe fallbacks', () {
    expect(JStudiosV075TimetableLabels.subject('InWi', ''), 'InWi');
    expect(
      JStudiosV075TimetableLabels.subject('Betriebswirtschaftslehre', ''),
      'BETR',
    );
    expect(JStudiosV075TimetableLabels.teacher('Herr Schmidt', ''), 'SCHM');
    expect(JStudiosV075TimetableLabels.teacher('', ''), '');
  });
  test('derived labels preserve complete Unicode grapheme clusters', () {
    expect(
      JStudiosV075TimetableLabels.subject('A\u0308sthetik', ''),
      'A\u0308STH',
    );
    expect(
      JStudiosV075TimetableLabels.subject('👩‍💻 Informatik', ''),
      '👩‍💻I',
    );
    expect(
      JStudiosV075TimetableLabels.teacher('Herr 👩‍💻abcdef', ''),
      '👩‍💻ABC',
    );
    expect(JStudiosV075TimetableLabels.teacher('Олена Їжакова', ''), 'ЇЖАК');
    expect(JStudiosV075TimetableLabels.subject('Łódź', ''), 'Łódź');
    expect(JStudiosV075TimetableLabels.subject('Informatik', '👩‍💻'), '👩‍💻');
  });
}
