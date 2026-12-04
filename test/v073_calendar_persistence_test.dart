import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  setUp(
    () async => root = await Directory.systemTemp.createTemp('v073_calendar_'),
  );
  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  Future<JStudiosSchoolRepository> open() => JStudiosSchoolRepository.open(
    tenantId: 'tenant-v073',
    userId: 'user-v073',
    rootDirectory: root.path,
    factory: ffi.databaseFactoryFfiNoIsolate,
  );

  test(
    'weekly change includes edited day, but never changes earlier weeks',
    () async {
      final repo = await open();
      final store = JStudiosV070Store(repo);
      final math = await repo.addSubject('Mathematik');
      await store.ensureDefaultTemplate();
      final earlier = DateTime(2026, 11, 2);
      final selected = DateTime(2026, 11, 9);
      final nextWeek = DateTime(2026, 11, 16);
      final version = (await store.templateForDate(selected)).toList();
      final changed = [
        version.first.copyWith(subjectId: math),
        ...version.skip(1),
      ];
      await store.saveDay(selected, changed, onlyThisDate: false);
      expect((await store.slotsOn(selected)).first.subjectId, math);
      expect((await store.slotsOn(nextWeek)).first.subjectId, math);
      expect((await store.slotsOn(earlier)).first.subjectId, isNull);
      expect(await store.historyCount(), 1);
      await repo.close();
    },
  );

  test(
    'converting selected date override to recurrence is immediately visible',
    () async {
      final repo = await open();
      final store = JStudiosV070Store(repo);
      final oldSubject = await repo.addSubject('Alt');
      final newSubject = await repo.addSubject('Neu');
      await store.ensureDefaultTemplate();
      final current = DateTime(2026, 11, 9);
      final anotherException = DateTime(2026, 11, 23);
      final base = await store.slotsOn(current);
      final exception = [
        base.first.copyWith(subjectId: oldSubject),
        ...base.skip(1),
      ];
      await store.saveDay(current, exception, onlyThisDate: true);
      await store.saveDay(anotherException, exception, onlyThisDate: true);
      expect(await store.hasDateOverride(current), isTrue);
      final recurring = [
        base.first.copyWith(subjectId: newSubject),
        ...base.skip(1),
      ];
      await store.saveDay(current, recurring, onlyThisDate: false);
      expect(await store.hasDateOverride(current), isFalse);
      expect((await store.slotsOn(current)).first.subjectId, newSubject);
      expect(
        (await store.slotsOn(DateTime(2026, 11, 16))).first.subjectId,
        newSubject,
      );
      expect(
        (await store.slotsOn(anotherException)).first.subjectId,
        oldSubject,
        reason: 'An exception on another date is never deleted silently',
      );
      expect(await store.historyCount(), 3);
      await repo.close();
    },
  );

  test(
    'a later weekly version does not replace earlier recurring versions',
    () async {
      final repo = await open();
      final store = JStudiosV070Store(repo);
      final wi = await repo.addSubject('WI');
      final bwr = await repo.addSubject('BWR');
      await store.ensureDefaultTemplate();
      final firstWeek = DateTime(2026, 11, 9);
      final later = DateTime(2026, 12, 7);
      final base = await store.templateForDate(firstWeek);
      await store.saveDay(firstWeek, [
        base.first.copyWith(subjectId: wi),
        ...base.skip(1),
      ], onlyThisDate: false);
      final next = await store.templateForDate(later);
      await store.saveDay(later, [
        next.first.copyWith(subjectId: bwr),
        ...next.skip(1),
      ], onlyThisDate: false);
      expect((await store.slotsOn(firstWeek)).first.subjectId, wi);
      expect((await store.slotsOn(DateTime(2026, 11, 30))).first.subjectId, wi);
      expect((await store.slotsOn(later)).first.subjectId, bwr);
      expect(
        (await store.slotsOn(DateTime(2026, 12, 14))).first.subjectId,
        bwr,
      );
      await repo.close();
    },
  );

  test('overlapping edits are rejected before any version is saved', () async {
    final repo = await open();
    final store = JStudiosV070Store(repo);
    await store.ensureDefaultTemplate();
    final day = DateTime(2026, 11, 9);
    final old = await store.slotsOn(day);
    await expectLater(
      store.saveDay(day, [
        const JStudiosV070Slot(id: 'a', startMinute: 470, endMinute: 520),
        const JStudiosV070Slot(id: 'b', startMinute: 500, endMinute: 560),
      ], onlyThisDate: false),
      throwsArgumentError,
    );
    expect((await store.slotsOn(day)).length, old.length);
    expect(await store.historyCount(), 0);
    await repo.close();
  });
}
