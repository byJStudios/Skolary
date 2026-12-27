import 'dart:async';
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
      // Hold the remote read after its comparison snapshot was taken.
      final source = a;
      final remote = b;
      final response = Completer<void>();
      final lateImport = response.future.then(
        (_) =>
            source.importSyncTables(exported, expectedLocalFingerprint: hash),
      );
      for (final name in ['Mathematik', 'Deutsch', 'Englisch']) {
        final id = await source.addSubject(name);
        await source.addGrade(
          subjectId: id,
          gradeTenths: 23,
          weight: 1,
          kind: 'oral',
          semester: '12.1',
        );
        await source.addGrade(
          subjectId: id,
          gradeTenths: 17,
          weight: 2,
          kind: 'written',
          semester: '12.1',
        );
      }
      final rejected = expectLater(lateImport, throwsStateError);
      response.complete();
      await rejected;
      await source.close();
      a = await JStudiosSchoolRepository.open(
        tenantId: 'tenant',
        userId: 'user',
        rootDirectory: left.path,
        factory: ffi.databaseFactoryFfi,
      );
      expect(await a.grades(), hasLength(6));
      final latest = await a.exportSyncTables();
      await remote.importSyncTables(latest, expectedLocalFingerprint: hash);
      expect(await remote.subjects(), hasLength(4));
      expect(await remote.grades(), hasLength(6));
      expect(
        JStudiosV080Snapshot(tables: await remote.exportSyncTables())
            .fingerprint,
        JStudiosV080Snapshot(tables: latest).fingerprint,
      );
    } finally {
      await a?.close();
      await b?.close();
      await left.delete(recursive: true);
      await right.delete(recursive: true);
    }
  });
}
