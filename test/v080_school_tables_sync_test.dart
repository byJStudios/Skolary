import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  setUpAll(ffi.sqfliteFfiInit);

  test('all school tables export and restore transactionally', () async {
    final left = await Directory.systemTemp.createTemp('sync-left');
    final right = await Directory.systemTemp.createTemp('sync-right');
    JStudiosSchoolRepository? a;
    JStudiosSchoolRepository? b;
    try {
      a = await JStudiosSchoolRepository.open(
        tenantId: 'tenant',
        userId: 'user',
        rootDirectory: left.path,
        factory: ffi.databaseFactoryFfi,
      );
      b = await JStudiosSchoolRepository.open(
        tenantId: 'tenant',
        userId: 'user',
        rootDirectory: right.path,
        factory: ffi.databaseFactoryFfi,
      );
      await a.addSubject('WI');
      final exported = await a.exportSyncTables();
      final hash = JStudiosV080Snapshot(tables: exported).fingerprint;
      expect(
        exported.keys.toSet(),
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      await b.importSyncTables(
        exported,
        expectedLocalFingerprint: JStudiosV080Snapshot(
          tables: await b.exportSyncTables(),
        ).fingerprint,
      );
      expect(
        JStudiosV080Snapshot(tables: await b.exportSyncTables()).fingerprint,
        hash,
      );
      expect((await b.subjects()).single.name, 'WI');
    } finally {
      await a?.close();
      await b?.close();
      await left.delete(recursive: true);
      await right.delete(recursive: true);
    }
  });
}
