import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('v070_'));
  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  Future<JStudiosSchoolRepository> open(String identity) =>
      JStudiosSchoolRepository.open(
        tenantId: 'tenant',
        userId: identity,
        rootDirectory: root.path,
        factory: ffi.databaseFactoryFfiNoIsolate,
      );

  test('unassigned bell times are placeholders, not attendance', () async {
    final repo = await open('a');
    final store = JStudiosV070Store(repo);
    await store.ensureDefaultTemplate();
    final monday = DateTime(2026, 11, 9);
    final slots = await store.slotsOn(monday);
    expect(slots.length, 8);
    expect(slots.every((slot) => slot.subjectId == null), isTrue);
    await expectLater(
      store.addTimedAbsence(
        day: monday,
        fromMinute: 470,
        toMinute: 890,
        kind: 'absence',
        status: 'pending',
        semester: '12.1',
      ),
      throwsStateError,
    );
    await repo.close();
  });

  test(
    'persisted lessons, minute calculations, and legacy data survive',
    () async {
      final repo = await open('a');
      final subjectId = await repo.addSubject('WI');
      await repo.addAttendance(
        day: DateTime(2026, 10, 1),
        lessons: 8,
        status: 'excused',
        kind: 'absence',
        semester: '12.1',
      );
      final store = JStudiosV070Store(repo);
      await store.ensureDefaultTemplate();
      final monday = DateTime(2026, 11, 9);
      final slots = (await store.slotsOn(monday))
          .map((s) => s.copyWith(subjectId: subjectId))
          .toList();
      await store.saveDay(monday, slots, onlyThisDate: false);
      final secondMonday = DateTime(2026, 11, 16);
      expect(
        (await store.slotsOn(secondMonday)).every((e) => e.isAssigned),
        isTrue,
      );
      await store.addTimedAbsence(
        day: monday,
        fromMinute: 9 * 60 + 15,
        toMinute: 9 * 60 + 50,
        kind: 'late',
        status: 'pending',
        semester: '12.1',
      );
      expect((await store.minuteTotals(semester: '12.1')).totalMinutes, 15);
      await store.setSubjectColor(subjectId, 0xFFEE7722);
      await repo.close();
      final reopened = await open('a');
      final again = JStudiosV070Store(reopened);
      expect((await again.subjectColors())[subjectId], 0xFFEE7722);
      expect((await again.timedAbsences()).single.netMinutes, 15);
      expect((await reopened.attendance()).single.lessons, 8);
      expect((await reopened.subjects()).single.name, 'WI');
      await reopened.close();
    },
  );

  test(
    'date overrides never alter later weeks or historical snapshots',
    () async {
      final repo = await open('a');
      final subjectId = await repo.addSubject('BWR');
      final store = JStudiosV070Store(repo);
      await store.ensureDefaultTemplate();
      final day = DateTime(2026, 11, 9);
      final standard = (await store.slotsOn(day))
          .map((slot) => slot.copyWith(subjectId: subjectId))
          .toList();
      await store.saveDay(day, standard, onlyThisDate: false);
      expect(await store.historyCount(), 1);
      await store.addTimedAbsence(
        day: day,
        fromMinute: 470,
        toMinute: 560,
        kind: 'absence',
        status: 'excused',
        semester: '12.1',
      );
      final before = (await store.timedAbsences()).single.netMinutes;
      await store.saveDay(day, [], onlyThisDate: true);
      expect(await store.historyCount(), 2);
      expect(await store.slotsOn(day), isEmpty);
      expect((await store.slotsOn(DateTime(2026, 11, 16))).length, 8);
      expect((await store.timedAbsences()).single.netMinutes, before);
      await repo.close();
    },
  );

  test(
    'same-status duplicates count once; conflicting status is rejected',
    () async {
      final repo = await open('a');
      final subjectId = await repo.addSubject('IT');
      final store = JStudiosV070Store(repo);
      await store.ensureDefaultTemplate();
      final monday = DateTime(2026, 11, 9);
      final slots = (await store.slotsOn(monday))
          .map((e) => e.copyWith(subjectId: subjectId))
          .toList();
      await store.saveDay(monday, slots, onlyThisDate: false);
      for (var i = 0; i < 2; i++) {
        await store.addTimedAbsence(
          day: monday,
          fromMinute: 470,
          toMinute: 515,
          kind: 'absence',
          status: 'pending',
          semester: '12.1',
        );
      }
      expect((await store.minuteTotals()).totalMinutes, 45);
      expect((await store.minuteTotals()).pendingCases, 2);
      final first = (await store.timedAbsences()).first;
      await store.changeTimedAbsenceStatus(first.id, 'pending');
      await expectLater(
        store.changeTimedAbsenceStatus(first.id, 'excused'),
        throwsStateError,
      );
      await expectLater(
        store.addTimedAbsence(
          day: monday,
          fromMinute: 480,
          toMinute: 500,
          kind: 'absence',
          status: 'excused',
          semester: '12.1',
        ),
        throwsStateError,
      );
      await repo.close();
    },
  );

  test('each Microsoft account gets its own timetable and colors', () async {
    final a = await open('alice');
    final b = await open('bob');
    final subject = await a.addSubject('Deutsch');
    final aa = JStudiosV070Store(a);
    final bb = JStudiosV070Store(b);
    await aa.ensureDefaultTemplate();
    await bb.ensureDefaultTemplate();
    await aa.setSubjectColor(subject, 0xFF123456);
    expect(await bb.subjectColors(), isEmpty);
    expect(await b.subjects(), isEmpty);
    await a.close();
    await b.close();
  });

  test('invalid overlapping schedule blocks are rejected', () {
    expect(
      () => JStudiosV070Store.validateSlots([
        const JStudiosV070Slot(id: 'a', startMinute: 470, endMinute: 515),
        const JStudiosV070Slot(id: 'b', startMinute: 500, endMinute: 540),
      ]),
      throwsArgumentError,
    );
  });
}
