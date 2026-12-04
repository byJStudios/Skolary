import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/lesson_blocks.dart';

void main() {
  JStudiosV070Slot slot(
    String id,
    int start,
    int end, {
    int? subject = 1,
    String teacher = 'A',
    String room = 'B102',
  }) => JStudiosV070Slot(
    id: id,
    startMinute: start,
    endMinute: end,
    subjectId: subject,
    teacher: teacher,
    room: room,
  );

  test('two consecutive, matching lessons become one presentation block', () {
    final original = [slot('a', 470, 515), slot('b', 515, 560)];
    final result = JStudiosV073LessonBlocks.collect(original);
    expect(result, hasLength(1));
    expect(result.single.durationMinutes, 90);
    expect(result.single.slots.map((s) => s.id), ['a', 'b']);
    expect(original, hasLength(2), reason: 'storage is never merged');
  });

  test('different room, teacher or any break keeps slots independent', () {
    final result = JStudiosV073LessonBlocks.collect([
      slot('a', 470, 515),
      slot('b', 515, 560, room: 'C203'),
      slot('c', 570, 615, room: 'C203'),
      slot('d', 615, 660, room: 'C203', teacher: 'B'),
    ]);
    expect(result, hasLength(4));
  });

  test('never group unassigned placeholders', () {
    final result = JStudiosV073LessonBlocks.collect([
      slot('a', 470, 515, subject: null),
      slot('b', 515, 560, subject: null),
    ]);
    expect(result, hasLength(2));
  });

  test('three consecutive matching hours produce a 135 minute block', () {
    final result = JStudiosV073LessonBlocks.collect([
      slot('a', 470, 515),
      slot('b', 515, 560),
      slot('c', 560, 605),
    ]);
    expect(result.single.slots.length, 3);
    expect(result.single.durationMinutes, 135);
  });
}
