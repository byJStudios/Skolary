import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  final monday = DateTime(2026, 11, 9);
  final exam = JStudiosV074Assessment(
    id: 'test-event',
    day: monday,
    fromMinute: 580,
    toMinute: 670,
    subjectId: 17,
    kind: 'exam',
    title: 'BWR-Klausur',
    notes: 'LS 11–12',
    semester: '12.1',
  );

  test('exam highlights only matching subject and intersecting periods', () {
    const lesson = JStudiosV070Slot(
      id: 'lesson',
      startMinute: 580,
      endMinute: 625,
      subjectId: 17,
    );
    const otherSubject = JStudiosV070Slot(
      id: 'other',
      startMinute: 580,
      endMinute: 625,
      subjectId: 19,
    );
    const nextPeriod = JStudiosV070Slot(
      id: 'next',
      startMinute: 625,
      endMinute: 670,
      subjectId: 17,
    );
    expect(exam.matches(monday, lesson), isTrue);
    expect(exam.matches(monday, nextPeriod), isTrue);
    expect(exam.matches(monday, otherSubject), isFalse);
    expect(exam.matches(DateTime(2026, 11, 10), lesson), isFalse);
  });

  test(
    'assessment database representation retains time and grade independence',
    () {
      final restored = JStudiosV074Assessment.fromRow(exam.toRow());
      expect(restored.id, exam.id);
      expect(restored.fromMinute, exam.fromMinute);
      expect(restored.toMinute, exam.toMinute);
      expect(restored.subjectId, exam.subjectId);
      expect(restored.kind, 'exam');
      expect(restored.notes, exam.notes);
    },
  );
}
