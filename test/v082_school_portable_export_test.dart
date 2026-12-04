import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/backup/school_portable_export.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

void main() {
  setUpAll(ffi.sqfliteFfiInit);
  test(
    'portable ZIP preserves all tables and is independently readable',
    () async {
      final dir = await Directory.systemTemp.createTemp('portable-fixture-');
      final repo = await JStudiosSchoolRepository.open(
        tenantId: 'private-fixture-tenant',
        userId: 'private-fixture-user',
        rootDirectory: dir.path,
        factory: ffi.databaseFactoryFfi,
      );
      try {
        final subject = await repo.addSubject(
          'Math <script>alert("x")</script>',
        );
        await repo.addGrade(
          subjectId: subject,
          gradeTenths: 17,
          weight: 2,
          kind: 'written',
          note: '=HYPERLINK("https://example.invalid","x")',
        );
        await JStudiosV070Store(repo)
            .ensureDefaultTemplate(defaultName: 'Fixture week');
        final before = JStudiosV080Snapshot(
          tables: await repo.exportSyncTables(),
        );
        final service = SchoolBackupService(
          repo,
          clock: () => DateTime.utc(2026, 11, 27),
        );
        final zip = ZipDecoder().decodeBytes(
          await service.exportPortable(),
          verify: true,
        );
        String read(String name) => utf8.decode(zip.findFile(name)!.content);
        expect(zip.files.length, 18);
        expect(read('open-encrypted-backup.html'), contains('PBKDF2'));
        final doc = jsonDecode(read('records.json')) as Map<String, dynamic>;
        expect(doc['format'], SchoolPortableExport.format);
        expect(doc['exportedAt'], '2026-11-27T00:00:00.000Z');
        expect(doc['tables'], before.canonicalTables);
        expect(read('records.json'), isNot(contains(repo.accountScope)));
        expect(read('records.json'), isNot(contains('private-fixture-user')));
        for (final table in JStudiosSchoolRepository.syncTables) {
          expect(zip.findFile('csv/$table.csv'), isNotNull);
        }
        expect(
          read('csv/report_grades.csv'),
          contains('"subject_id","semester","grade","entered_at"'),
        );
        expect(read('csv/grades.csv'), contains("'=HYPERLINK"));
        expect(read('index.html'), contains('&lt;script&gt;'));
        expect(read('index.html'), isNot(contains('<script>')));
        expect(read('index.html'), contains('Content-Security-Policy'));
        expect(
          JStudiosV080Snapshot(tables: await repo.exportSyncTables())
              .fingerprint,
          before.fingerprint,
        );
      } finally {
        await repo.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test('unknown table sets and unexpected columns fail closed', () {
    expect(
      () => SchoolPortableExport.encode(
        JStudiosV080Snapshot(tables: {}),
        DateTime.utc(2026),
      ),
      throwsFormatException,
    );
    final tables = {
      for (final key in SchoolPortableExport.columns.keys)
        key: <Map<String, Object?>>[],
    };
    tables['subjects']!.add({'id': 1, 'unexpected': 'secret'});
    expect(
      () => SchoolPortableExport.encode(
        JStudiosV080Snapshot(tables: tables),
        DateTime.utc(2026),
      ),
      throwsFormatException,
    );
  });
}
