import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/slot_insert.dart';

void main() {
  const freeOne = JStudiosV070Slot(
    id: 'free1',
    startMinute: 470,
    endMinute: 515,
  );
  const freeTwo = JStudiosV070Slot(
    id: 'free2',
    startMinute: 515,
    endMinute: 560,
  );
  const assigned = JStudiosV070Slot(
    id: 'filled',
    startMinute: 580,
    endMinute: 625,
    subjectId: 2,
  );

  test('new lesson replaces unassigned slot and keeps the filled hour', () {
    final result = JStudiosV074SlotInsert.insert(
      current: [freeOne, freeTwo, assigned],
      start: 470,
      end: 515,
      subjectId: 3,
      room: 'B104',
      teacher: 'Schmidt',
    );
    expect(result, hasLength(3));
    expect(result.where((s) => s.subjectId == 3).single.room, 'B104');
    expect(result.where((s) => s.subjectId == 2).single.id, assigned.id);
    expect(result.where((s) => s.id == 'free1'), isEmpty);
  });

  test('double lesson creates two stored periods without crossing a break', () {
    final result = JStudiosV074SlotInsert.insert(
      current: [freeOne, freeTwo],
      start: 470,
      end: 560,
      subjectId: 6,
      teacher: 'Meier',
      room: 'A102',
      doubleLesson: true,
    );
    expect(result, hasLength(2));
    expect(result[0].endMinute, 515);
    expect(result[1].startMinute, 515);
    expect(result.every((s) => s.subjectId == 6), isTrue);
  });

  test('occupied teaching never overwritten when adding', () {
    expect(
      () => JStudiosV074SlotInsert.insert(
        current: [freeOne, assigned],
        start: 580,
        end: 625,
        subjectId: 3,
        room: '',
        teacher: '',
      ),
      throwsStateError,
    );
  });

  test('a partial empty period stays available after inserting', () {
    final result = JStudiosV074SlotInsert.insert(
      current: [freeOne],
      start: 490,
      end: 530,
      subjectId: 3,
      room: '',
      teacher: '',
    );
    expect(result, hasLength(2));
    expect(result.first.startMinute, 470);
    expect(result.first.endMinute, 490);
    expect(result.first.subjectId, isNull);
    expect(result.last.startMinute, 490);
    expect(result.last.endMinute, 530);
    expect(result.last.subjectId, 3);
  });

  test('an empty 90-minute block can become one 45-minute lesson', () {
    const freeDouble = JStudiosV070Slot(
      id: 'free90',
      startMinute: 470,
      endMinute: 560,
    );
    final result = JStudiosV074SlotInsert.insert(
      current: [freeDouble],
      start: 470,
      end: 515,
      subjectId: 4,
      room: '',
      teacher: '',
      replaceId: freeDouble.id,
    );
    // A replaced empty slot must retain its unused 45-minute remainder.
    expect(result.where((s) => s.subjectId == 4), hasLength(1));
    expect(result.where((s) => s.subjectId == null), hasLength(1));
    expect(result.where((s) => s.subjectId == null).single.startMinute, 515);
  });

  test('scheduled bell-time pause cannot be overwritten', () {
    expect(
      () => JStudiosV074SlotInsert.insert(
        current: [freeOne, freeTwo],
        start: 515,
        end: 605,
        subjectId: 3,
        room: '',
        teacher: '',
        doubleLesson: true,
      ),
      throwsArgumentError,
    );
  });
}
