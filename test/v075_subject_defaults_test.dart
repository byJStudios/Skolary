import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory folder;
  setUp(
    () async => folder = await Directory.systemTemp.createTemp(
      'v075_subject_defaults_',
    ),
  );
  tearDown(() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  });
  Future<JStudiosSchoolRepository> open() => JStudiosSchoolRepository.open(
    tenantId: 'tenant-v075',
    userId: 'student-v075',
    rootDirectory: folder.path,
    factory: ffi.databaseFactoryFfiNoIsolate,
  );

  test(
    'teacher, room and color survive closing and reopening SQLite',
    () async {
      var repo = await open();
      final subjectId = await repo.addSubject('BWR');
      final store = JStudiosV070Store(repo);
      await store.saveSubjectDefaults(
        subjectId,
        teacher: 'Schmidt',
        room: 'B104',
      );
      await store.setSubjectColor(subjectId, 0xFF005A35);
      expect((await store.subjectDefaults())[subjectId]?.teacher, 'Schmidt');
      expect((await store.subjectColors())[subjectId], 0xFF005A35);
      await repo.close();

      repo = await open();
      final reopened = JStudiosV070Store(repo);
      final data = await reopened.subjectDefaults();
      expect(data[subjectId]?.room, 'B104');
      expect(data[subjectId]?.teacher, 'Schmidt');
      expect((await reopened.subjectColors())[subjectId], 0xFF005A35);
      expect((await repo.subjects()).single.name, 'BWR');
      await repo.close();
    },
  );

  test('old subjects without master data remain valid', () async {
    final repo = await open();
    await repo.addSubject('WI');
    final store = JStudiosV070Store(repo);
    expect(await store.subjectDefaults(), isEmpty);
    expect((await repo.subjects()).single.name, 'WI');
    await repo.close();
  });
}
