import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  setUpAll(ffi.sqfliteFfiInit);
  test(
    'Merge validation uses SQL transaction rollback, never alters records',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'jstudios-validation',
      );
      JStudiosSchoolRepository? repository;
      try {
        repository = await JStudiosSchoolRepository.open(
          tenantId: 'test',
          userId: 'safe',
          rootDirectory: directory.path,
          factory: ffi.databaseFactoryFfi,
        );
        await repository.addSubject('WI');
        final original = await repository.exportSyncTables();
        final hash = JStudiosV080Snapshot(tables: original).fingerprint;
        final proposed = <String, List<Map<String, Object?>>>{
          for (final item in original.entries)
            item.key: [
              for (final row in item.value) Map<String, Object?>.from(row),
            ],
        };
        proposed['subjects']!.add({
          'id': 98,
          'name': 'Informatik',
          'category': 'regular',
          'created_at': DateTime.utc(2026).toIso8601String(),
        });
        await repository.validateSyncTables(
          proposed,
          expectedLocalFingerprint: hash,
        );
        final after = JStudiosV080Snapshot(
          tables: await repository.exportSyncTables(),
        );
        expect(after.fingerprint, hash);
        expect((await repository.subjects()).single.name, 'WI');
      } finally {
        await repository?.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
