import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('v060_');
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<JStudiosSchoolRepository> open(String user) =>
      JStudiosSchoolRepository.open(
        tenantId: 'test-tenant',
        userId: user,
        rootDirectory: root.path,
        factory: ffi.databaseFactoryFfi,
      );

  test('schema v2 migrates to v3 without losing marks or reports', () async {
    final folder = Directory(path.join(root.path, 'jstudios_school_records'));
    await folder.create(recursive: true);
    final file = path.join(
      folder.path,
      JStudiosSchoolRepository.scopedFileName('test-tenant', 'migration'),
    );
    final db = await ffi.databaseFactoryFfi.openDatabase(
      file,
      options: sqlite.OpenDatabaseOptions(
        singleInstance: false,
        version: 2,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE subjects (id INTEGER PRIMARY KEY, name TEXT NOT NULL, created_at TEXT NOT NULL, category TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE grades (id INTEGER PRIMARY KEY, subject_id INTEGER NOT NULL, grade_tenths INTEGER NOT NULL, weight INTEGER NOT NULL, kind TEXT NOT NULL, created_at TEXT NOT NULL, semester TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE report_grades (subject_id INTEGER NOT NULL, semester TEXT NOT NULL, grade INTEGER NOT NULL, entered_at TEXT NOT NULL, PRIMARY KEY(subject_id, semester))',
          );
          await db.insert('subjects', {
            'id': 1,
            'name': 'WI',
            'created_at': '2026-01-01',
            'category': 'regular',
          });
          await db.insert('grades', {
            'id': 2,
            'subject_id': 1,
            'grade_tenths': 17,
            'weight': 1,
            'kind': 'written',
            'created_at': '2026-01-01',
            'semester': '2026/27-1',
          });
          await db.insert('report_grades', {
            'subject_id': 1,
            'semester': '2026/27-1',
            'grade': 2,
            'entered_at': '2026-01-01',
          });
        },
      ),
    );
    await db.close();
    final repo = await open('migration');
    expect((await repo.subjects()).single.name, 'WI');
    expect((await repo.grades()).single.gradeTenths, 17);
    expect((await repo.reportGrades()).single.grade, 2);
    await repo.addAttendance(
      day: DateTime(2026, 11, 5),
      lessons: 3,
      status: 'pending',
      kind: 'absence',
      semester: '2026/27-1',
    );
    expect((await repo.attendance()).single.lessons, 3);
    await repo.close();
  });

  test(
    'attendance CRUD persists; separate users never share entries',
    () async {
      final alice = await open('alice');
      final bob = await open('bob');
      final id = await alice.addAttendance(
        day: DateTime(2026, 11, 5),
        lessons: 4,
        status: 'pending',
        kind: 'absence',
        semester: '2026/27-1',
        note: 'Praktikum',
      );
      expect(await bob.attendance(), isEmpty);
      await alice.updateAttendance(
        id: id,
        day: DateTime(2026, 11, 5),
        lessons: 2,
        status: 'excused',
        kind: 'late',
        semester: '2026/27-1',
      );
      expect((await alice.attendance()).single.status, 'excused');
      expect((await alice.attendance()).single.lessons, 2);
      expect(await alice.attendance(semester: '2025/26-2'), isEmpty);
      await alice.close();
      final reopened = await open('alice');
      expect((await reopened.attendance()).single.kind, 'late');
      await reopened.deleteAttendance(id);
      expect(await reopened.attendance(), isEmpty);
      await reopened.close();
      await bob.close();
    },
  );

  test('grade editing changes data without deleting the subject', () async {
    final repo = await open('edit');
    final subjectId = await repo.addSubject('BWR');
    final gradeId = await repo.addGrade(
      subjectId: subjectId,
      gradeTenths: 23,
      weight: 1,
      kind: 'written',
      semester: '2026/27-1',
    );
    await repo.updateGrade(
      id: gradeId,
      subjectId: subjectId,
      gradeTenths: 17,
      kind: 'other',
      semester: '2026/27-1',
    );
    final saved = (await repo.grades()).single;
    expect(saved.gradeTenths, 17);
    expect(saved.kind, 'other');
    expect((await repo.subjects()).single.name, 'BWR');
    await repo.close();
  });

  test('invalid status and invalid lesson count are rejected', () async {
    final repo = await open('invalid');
    await expectLater(
      repo.addAttendance(
        day: DateTime(2026),
        lessons: 0,
        status: 'pending',
        kind: 'absence',
        semester: '2026/27-1',
      ),
      throwsArgumentError,
    );
    await expectLater(
      repo.addAttendance(
        day: DateTime(2026),
        lessons: 3,
        status: 'unknown',
        kind: 'absence',
        semester: '2026/27-1',
      ),
      throwsArgumentError,
    );
    await repo.close();
  });
}
