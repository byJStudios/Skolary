import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_sqlite_watermark_store.dart';

String mark(int sequence, int build, {OtaChannel channel = OtaChannel.pilot}) =>
    encodeOtaWatermark(OtaWatermark(channel, sequence, build, 'a' * 64));

void main() {
  setUpAll(sqfliteFfiInit);
  late Directory folder;
  late String databasePath;
  late OtaSqliteWatermarkStore store;
  Future<OtaSqliteWatermarkStore> open() => OtaSqliteWatermarkStore.open(
    factory: databaseFactoryFfi,
    databasePath: databasePath,
  );

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('skolary_ota_test_');
    databasePath = path.join(folder.path, OtaSqliteWatermarkStore.filename);
    store = await open();
  });
  tearDown(() async {
    await store.close();
    await folder.delete(recursive: true);
  });

  test('transactional watermark persists across database reopen; channels isolated', () async {
    final first = mark(1, 60);
    expect(await store.compareAndSet(OtaChannel.pilot, null, first), isTrue);
    expect(
      await store.compareAndSet(
        OtaChannel.stable,
        null,
        mark(1, 60, channel: OtaChannel.stable),
      ),
      isTrue,
    );
    await store.close();
    store = await open();
    expect(await store.read(OtaChannel.pilot), first);
    expect(
      await store.compareAndSet(OtaChannel.pilot, null, mark(2, 61)),
      isFalse,
    );
    expect(
      await store.compareAndSet(OtaChannel.pilot, first, mark(2, 61)),
      isTrue,
    );
    expect(
      await store.read(OtaChannel.stable),
      mark(1, 60, channel: OtaChannel.stable),
    );
  });

  test('concurrent compare and set has exactly one winner', () async {
    final initial = mark(1, 60);
    await store.compareAndSet(OtaChannel.pilot, null, initial);
    final results = await Future.wait([
      store.compareAndSet(OtaChannel.pilot, initial, mark(2, 61)),
      store.compareAndSet(OtaChannel.pilot, initial, mark(3, 62)),
    ]);
    expect(results.where((v) => v).length, 1);
    expect(
      await store.read(OtaChannel.pilot),
      results.first ? mark(2, 61) : mark(3, 62),
    );
  });

  test('adapter also rejects decreasing or invalid state', () async {
    final current = mark(4, 64);
    await store.compareAndSet(OtaChannel.pilot, null, current);
    await expectLater(
      store.compareAndSet(OtaChannel.pilot, current, mark(3, 65)),
      throwsStateError,
    );
    await expectLater(
      store.compareAndSet(OtaChannel.pilot, current, mark(5, 63)),
      throwsStateError,
    );
    await expectLater(
      store.compareAndSet(OtaChannel.pilot, current, '{}'),
      throwsFormatException,
    );
    expect(await store.read(OtaChannel.pilot), current);
  });
  test(
    'daily cache is channel scoped and only written at current watermark',
    () async {
      final first = mark(1, 60);
      await store.compareAndSet(OtaChannel.pilot, null, first);
      final old = decodeOtaWatermark(first, OtaChannel.pilot);
      await store.rememberDailyCatalog(old, '2026-12-05', 'fixture-one');
      expect(
        await store.readDailyCatalog(OtaChannel.pilot, '2026-12-05'),
        'fixture-one',
      );
      expect(
        await store.readDailyCatalog(OtaChannel.owner, '2026-12-05'),
        isNull,
      );
      expect(
        await store.readDailyCatalog(OtaChannel.pilot, '2026-12-06'),
        isNull,
      );
      final next = mark(2, 61);
      await store.compareAndSet(OtaChannel.pilot, first, next);
      await store.rememberDailyCatalog(old, '2026-12-06', 'obsolete');
      expect(
        await store.readDailyCatalog(OtaChannel.pilot, '2026-12-06'),
        isNull,
      );
      await store.rememberDailyCatalog(
        decodeOtaWatermark(next, OtaChannel.pilot),
        '2026-12-06',
        'fixture-two',
      );
      await store.close();
      store = await open();
      expect(
        await store.readDailyCatalog(OtaChannel.pilot, '2026-12-06'),
        'fixture-two',
      );
      expect(
        await store.readDailyCatalog(OtaChannel.pilot, '2026-12-05'),
        isNull,
      );
    },
  );
}
