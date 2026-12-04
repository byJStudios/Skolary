import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory folder;
  setUp(
    () async =>
        folder = await Directory.systemTemp.createTemp('v075_rc2_labels_'),
  );
  tearDown(() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  });
  Future<JStudiosSchoolRepository> open() => JStudiosSchoolRepository.open(
    tenantId: 'tenant-v075-rc2',
    userId: 'student-v075-rc2',
    rootDirectory: folder.path,
    factory: ffi.databaseFactoryFfiNoIsolate,
  );

  test(
    'subject and teacher abbreviations persist without modifying slots',
    () async {
      var repo = await open();
      final id = await repo.addSubject('Betriebswirtschaftslehre');
      var store = JStudiosV070Store(repo);
      await store.saveSubjectDefaults(id, teacher: 'Schmidt', room: 'B104');
      await store.saveSubjectLabels(id, subject: 'BWR', teacher: 'SCHM');
      await repo.close();
      repo = await open();
      store = JStudiosV070Store(repo);
      expect((await store.subjectLabels())[id]?.subject, 'BWR');
      expect((await store.subjectLabels())[id]?.teacher, 'SCHM');
      expect((await store.subjectDefaults())[id]?.room, 'B104');
      expect((await repo.subjects()).single.name, 'Betriebswirtschaftslehre');
      await repo.close();
    },
  );

  test('subjects that predate RC2 have no forced labels', () async {
    final repo = await open();
    await repo.addSubject('WI');
    expect(await JStudiosV070Store(repo).subjectLabels(), isEmpty);
    await repo.close();
  });
}
