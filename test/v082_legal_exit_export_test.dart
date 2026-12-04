import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:schul_manager_2/data/backup/legal_exit_export.dart';
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

void main() {
  setUpAll(ffi.sqfliteFfiInit);
  late Directory dir;
  late String scope, file;
  late bool active;
  late int opens;
  late List<int> original;
  LegalExitExport service({
    String? account,
    Future<ffi.Database?> Function(String)? open,
  }) => LegalExitExport(
    scope: account ?? scope,
    sessionActive: () => active,
    now: () => DateTime.utc(2026, 11, 29),
    openExistingReadOnly:
        open ??
        (s) async {
          opens++;
          expect(s, scope);
          return ffi.databaseFactoryFfi.openDatabase(
            file,
            options: ffi.OpenDatabaseOptions(
              readOnly: true,
              singleInstance: false,
            ),
          );
        },
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('legal-exit-fixture-');
    active = true;
    opens = 0;
    scope = JStudiosSchoolRepository.scopedFileName(
      'synthetic-tenant',
      'synthetic-user',
    );
    file = p.join(dir.path, 'jstudios_school_records', scope);
    final repo = await JStudiosSchoolRepository.open(
      tenantId: 'synthetic-tenant',
      userId: 'synthetic-user',
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    try {
      final id = await repo.addSubject('Fixture Math');
      await repo.addGrade(
        subjectId: id,
        gradeTenths: 17,
        weight: 2,
        kind: 'written',
        note: 'fixture note',
      );
    } finally {
      await repo.close();
    }
    original = await File(file).readAsBytes();
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'read-only exit exports real existing fixture without modifying bytes',
    () async {
      final result = await service().export();
      expect(result, isNotNull);
      final zip = ZipDecoder().decodeBytes(result!, verify: true);
      final doc =
          jsonDecode(utf8.decode(zip.findFile('records.json')!.content)) as Map;
      expect(doc['tables']['subjects'].single['name'], 'Fixture Math');
      expect(doc['tables']['grades'].single['note'], 'fixture note');
      expect(zip.files.length, 18);
      expect(await File(file).readAsBytes(), original);
    },
  );
  test('matches existing normal portable export tables', () async {
    final result = await service().export();
    final repo = await JStudiosSchoolRepository.open(
      tenantId: 'synthetic-tenant',
      userId: 'synthetic-user',
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    try {
      final normal = await SchoolBackupService(
        repo,
        clock: () => DateTime.utc(2026, 11, 29),
      ).exportPortable();
      String records(List<int> bytes) => utf8.decode(
        ZipDecoder().decodeBytes(bytes).findFile('records.json')!.content,
      );
      expect(records(result!), records(normal));
    } finally {
      await repo.close();
    }
  });
  test('missing existing storage returns no archive', () async {
    expect(await service(open: (_) async => null).export(), isNull);
  });
  test('invalid scope and revoked session never open database', () async {
    await expectLater(service(account: '../other').export(), throwsStateError);
    active = false;
    await expectLater(service().export(), throwsStateError);
    expect(opens, 0);
  });
  test('revocation while opening cannot return data', () async {
    final c = service(
      open: (_) async {
        final db = await ffi.databaseFactoryFfi.openDatabase(
          file,
          options: ffi.OpenDatabaseOptions(
            readOnly: true,
            singleInstance: false,
          ),
        );
        active = false;
        return db;
      },
    );
    await expectLater(c.export(), throwsStateError);
    active = true;
    await expectLater(c.export(), throwsStateError);
    expect(await File(file).readAsBytes(), original);
  });
  test('unknown schema is not migrated', () async {
    final db = await ffi.databaseFactoryFfi.openDatabase(file);
    await db.execute('PRAGMA user_version=2');
    await db.close();
    final before = await File(file).readAsBytes();
    await expectLater(service().export(), throwsStateError);
    expect(await File(file).readAsBytes(), before);
  });
  test('unexpected extra column is not exported', () async {
    final db = await ffi.databaseFactoryFfi.openDatabase(file);
    await db.execute('ALTER TABLE subjects ADD COLUMN secret TEXT');
    await db.close();
    final before = await File(file).readAsBytes();
    await expectLater(service().export(), throwsStateError);
    expect(await File(file).readAsBytes(), before);
  });
}
