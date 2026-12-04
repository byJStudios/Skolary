import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/timetable/sqlite_untis_day_cache.dart';
import 'package:schul_manager_2/domain/calendar_models.dart';
import 'package:schul_manager_2/domain/timetable_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  final scope = UntisCacheScope(
    account: 'fixture',
    school: 'school',
    student: '7',
    mappingVersion: 'v1',
  );
  final other = UntisCacheScope(
    account: 'fixture',
    school: 'school',
    student: '7',
    mappingVersion: 'v2',
  );
  final day = DateTime(2026, 11, 30);
  final slot = JStudiosV070Slot(
    id: 'untis:1',
    startMinute: 480,
    endMinute: 525,
    subjectId: 42,
  );
  late Directory dir;
  late SqliteUntisDayCache cache;
  late DateTime now;
  Future<SqliteUntisDayCache> open({UntisCacheScope? selected}) async {
    final s = selected ?? scope;
    return SqliteUntisDayCache.open(
      factory: ffi.databaseFactoryFfi,
      databasePath: '${dir.path}/${s.filename}',
      scope: s,
      clock: () => now,
      maxDays: 2,
    );
  }

  TimetableDay value(
    DateTime d, {
    List<JStudiosV070Slot>? slots,
    DateTime? fetched,
  }) => TimetableDay(
    day: d,
    origin: TimetableOrigin.remote,
    slots: slots ?? [slot],
    fetchedAt: fetched ?? now,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('untis-cache-');
    now = DateTime.utc(2026, 11, 30, 12);
    cache = await open();
  });
  tearDown(() async {
    await cache.close();
    await dir.delete(recursive: true);
  });
  test(
    'reopen preserves day, original fetch time and explicit empty day',
    () async {
      await cache.write(value(day));
      await cache.write(value(day.add(const Duration(days: 1)), slots: []));
      await cache.close();
      cache = await open();
      expect((await cache.read(day))!.slots.single.subjectId, 42);
      expect((await cache.read(day))!.fetchedAt, now);
      expect(
        (await cache.read(day.add(const Duration(days: 1))))!.slots,
        isEmpty,
      );
    },
  );
  test('mapping version and account scope never reuse old cache', () async {
    await cache.write(value(day));
    final separate = await open(selected: other);
    try {
      expect(await separate.read(day), isNull);
    } finally {
      await separate.close();
    }
    expect(scope.filename, isNot(other.filename));
  });
  test('bounded retention and stale cache', () async {
    await cache.write(value(day));
    now = now.add(const Duration(minutes: 1));
    await cache.write(value(day.add(const Duration(days: 1))));
    now = now.add(const Duration(minutes: 1));
    await cache.write(value(day.add(const Duration(days: 2))));
    expect(await cache.read(day), isNull);
    now = now.add(const Duration(days: 8));
    expect(await cache.read(day.add(const Duration(days: 1))), isNull);
  });
  test('late older response cannot overwrite newer entry; same timestamp conflict blocks', () async {
    await cache.write(value(day));
    await cache.write(
      value(day, slots: [], fetched: now.subtract(const Duration(minutes: 1))),
    );
    expect((await cache.read(day))!.slots, isNotEmpty);
    await expectLater(cache.write(value(day, slots: [])), throwsStateError);
    expect((await cache.read(day))!.slots, isNotEmpty);
  });
  test('invalid origin and foreign filenames rejected', () async {
    await expectLater(
      cache.write(
        TimetableDay(
          day: day,
          origin: TimetableOrigin.local,
          slots: [slot],
          fetchedAt: now,
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      SqliteUntisDayCache.open(
        factory: ffi.databaseFactoryFfi,
        databasePath: '${dir.path}/school.sqlite',
        scope: scope,
        clock: () => now,
      ),
      throwsArgumentError,
    );
  });
  test(
    'tampered payload fails closed, never replaced with an empty schedule',
    () async {
      await cache.write(value(day));
      await cache.close();
      final db = await ffi.databaseFactoryFfi.openDatabase(
        '${dir.path}/${scope.filename}',
      );
      await db.update('untis_day', {'payload': '[]'});
      await db.close();
      cache = await open();
      await expectLater(cache.read(day), throwsFormatException);
    },
  );
}
