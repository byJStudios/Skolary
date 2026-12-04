import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/timetable/untis_day_mapper.dart';
import 'package:schul_manager_2/domain/timetable_source.dart';

void main() {
  final date = DateTime(2026, 11, 30);
  final mapper = UntisDayMapper(
    school: 'fixture-school',
    student: 7,
    subjectIds: {1: 42},
    localSubjects: {42},
  );
  Map<String, dynamic> ref(int id, [String status = 'REGULAR']) => {
    'id': id,
    'status': status,
  };
  Map<String, dynamic> period(
    int id,
    String start,
    String end, {
    String status = 'REGULAR',
  }) => {
    'id': id,
    'start': '2026-11-30T$start',
    'end': '2026-11-30T$end',
    'status': status,
    'students': [ref(7)],
    'subjects': [ref(1)],
    'rooms': [ref(2)],
    'teachers': [ref(3, 'REMOVED'), ref(4, 'ADDED')],
  };
  Map<String, dynamic> doc(List<Map<String, dynamic>> periods) => {
    'headerData': {
      'school': {'tenantId': 'fixture-school'},
    },
    'masterData': {
      'subjects': [
        {'id': 1, 'displayName': 'Fixture maths'},
      ],
      'rooms': [
        {'id': 2, 'displayName': 'R1'},
      ],
      'teachers': [
        {'id': 3, 'displayName': 'Old'},
        {'id': 4, 'displayName': 'New'},
      ],
    },
    'timetableData': {'periods': periods},
  };
  test('maps independent periods, cancellations and substitute resources', () {
    final slots = mapper.map(
      jsonEncode(
        doc([
          period(2, '08:45', '09:30', status: 'CANCELLED'),
          period(1, '08:00', '08:45'),
          period(3, '09:45', '10:30', status: 'CHANGED'),
        ]),
      ),
      date,
    );
    expect(slots.map((s) => s.id), ['untis:1', 'untis:3']);
    expect(slots.first.subjectId, 42);
    expect(slots.first.teacher, 'New');
    expect(slots.first.room, 'R1');
    expect(slots.first.startMinute, 480);
    expect(slots.last.endMinute, 630);
  });
  test(
    'empty day remains authoritative',
    () => expect(mapper.map(jsonEncode(doc([])), date), isEmpty),
  );
  test('cancellations remain visible and never count as instruction', () {
    final cancelled = period(1, '08:00', '08:45', status: 'CANCELLED');
    cancelled['students'] = [ref(7, 'REMOVED')];
    final replacement = period(2, '08:00', '08:45', status: 'ADDITIONAL');
    final details = mapper.mapDetails(
      jsonEncode(doc([cancelled, replacement])),
      date,
    );
    expect(details.periods.length, 2);
    expect(details.periods.first.cancelled, isTrue);
    expect(details.periods.first.countsAsInstruction, isFalse);
    expect(details.periods.last.status, UntisPeriodStatus.additional);
    expect(details.effectiveSlots.single.id, 'untis:2');
    expect(details.effectiveSlots.single.range.duration, 45);
    expect(details.periods.last.previousTeachers, 'Old');
    expect(details.periods.last.slot.teacher, 'New');
  });
  test('room and subject changes retain original resource labels', () {
    final p = period(1, '08:00', '08:45', status: 'CHANGED');
    p['rooms'] = [ref(2, 'REMOVED'), ref(5, 'ADDED')];
    p['subjects'] = [ref(6, 'REMOVED'), ref(1)];
    final d = doc([p]);
    d['masterData']['rooms'].add({'id': 5, 'displayName': 'R2'});
    d['masterData']['subjects'].add({'id': 6, 'displayName': 'Old subject'});
    final detail = mapper.mapDetails(jsonEncode(d), date).periods.single;
    expect(detail.changed, isTrue);
    expect(detail.previousRooms, 'R1');
    expect(detail.slot.room, 'R2');
    expect(detail.previousSubjects, 'Old subject');
    expect(detail.subjectLabel, 'Fixture maths');
  });
  test(
    'cancelled-only day differs from empty day and rejects foreign membership',
    () {
      final p = period(1, '08:00', '08:45', status: 'CANCELLED');
      final details = mapper.mapDetails(jsonEncode(doc([p])), date);
      expect(details.periods.length, 1);
      expect(details.effectiveSlots, isEmpty);
      p['students'] = [ref(8)];
      expect(
        () => mapper.mapDetails(jsonEncode(doc([p])), date),
        throwsFormatException,
      );
    },
  );
  test('wrong school rejected', () {
    final d = doc([]);
    d['headerData']['school']['tenantId'] = 'foreign';
    expect(() => mapper.map(jsonEncode(d), date), throwsFormatException);
  });
  test('unmapped subject and foreign student fail closed', () {
    final p = period(1, '08:00', '08:45')..['subjects'] = [ref(9)];
    expect(() => mapper.map(jsonEncode(doc([p])), date), throwsFormatException);
    p['subjects'] = [ref(1)];
    p['students'] = [ref(8)];
    expect(() => mapper.map(jsonEncode(doc([p])), date), throwsFormatException);
  });
  test('unknown statuses, UTC, duplicates and overlaps rejected', () {
    final p = period(1, '08:00', '08:45');
    expect(
      () => mapper.map(jsonEncode(doc([p, p])), date),
      throwsFormatException,
    );
    expect(
      () => mapper.map(jsonEncode(doc([p, period(2, '08:30', '09:15')])), date),
      throwsFormatException,
    );
    expect(
      () => mapper.map(
        jsonEncode(doc([period(1, '08:00', '08:45', status: 'UNKNOWN')])),
        date,
      ),
      throwsFormatException,
    );
    p['start'] = '2026-11-30T08:00Z';
    expect(() => mapper.map(jsonEncode(doc([p])), date), throwsFormatException);
  });
  test(
    'revocation after read discards response; no remote call when inactive',
    () async {
      var active = true, calls = 0;
      final provider = UntisTimetableProvider(
        mapper: mapper,
        active: () => active,
        readDay: (d) async {
          expect(d, date);
          calls++;
          active = false;
          return jsonEncode(doc([]));
        },
      );
      await expectLater(
        provider.slotsOn(date),
        throwsA(isA<TimetableUnavailable>()),
      );
      await expectLater(
        provider.slotsOn(date),
        throwsA(isA<TimetableUnavailable>()),
      );
      expect(calls, 1);
    },
  );
}
