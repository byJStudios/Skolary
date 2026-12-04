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
    root = await Directory.systemTemp.createTemp('v051_');
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<JStudiosSchoolRepository> open(String user) =>
      JStudiosSchoolRepository.open(
        tenantId: 'tenant',
        userId: user,
        rootDirectory: root.path,
        factory: ffi.databaseFactoryFfi,
      );

  test('v1 -> v2 migration preserves subjects and old grades', () async {
    final directory = Directory(
      path.join(root.path, 'jstudios_school_records'),
    );
    await directory.create(recursive: true);
    final file = path.join(
      directory.path,
      JStudiosSchoolRepository.scopedFileName('tenant', 'legacy'),
    );
    final database = await ffi.databaseFactoryFfi.openDatabase(
      file,
      options: sqlite.OpenDatabaseOptions(
        singleInstance: false,
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE subjects (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL COLLATE NOCASE UNIQUE,
              created_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE grades (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              subject_id INTEGER NOT NULL,
              grade_tenths INTEGER NOT NULL CHECK(grade_tenths BETWEEN 10 AND 60),
              weight INTEGER NOT NULL CHECK(weight BETWEEN 1 AND 5),
              kind TEXT NOT NULL CHECK(kind IN ('written', 'oral', 'other')),
              created_at TEXT NOT NULL,
              FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE
            )
          ''');
          await db.insert('subjects', {
            'id': 5,
            'name': 'Wirtschaftsinformatik',
            'created_at': '2026-01-01T00:00:00Z',
          });
          await db.insert('grades', {
            'id': 11,
            'subject_id': 5,
            'grade_tenths': 23,
            'weight': 3,
            'kind': 'written',
            'created_at': '2026-01-01T00:00:00Z',
          });
        },
      ),
    );
    await database.close();

    final upgraded = await open('legacy');
    final subjects = await upgraded.subjects();
    final grades = await upgraded.grades();
    expect(subjects.single.id, 5);
    expect(subjects.single.category, 'regular');
    expect(grades.single.id, 11);
    expect(grades.single.semester, 'unassigned');
    expect(grades.single.weight, 3);
    await upgraded.setReportGrade(subjectId: 5, semester: '12.1', grade: 2);
    expect((await upgraded.reportGrades()).single.grade, 2);
    await upgraded.close();
  });

  test('independent handles survive closing the previous tab', () async {
    final subjectsTab = await open('connection');
    await subjectsTab.addSubject('WI');
    final gradesTab = await open('connection');
    await subjectsTab.close();
    expect((await gradesTab.subjects()).single.name, 'WI');
    await gradesTab.addGrade(
      subjectId: (await gradesTab.subjects()).single.id,
      gradeTenths: 17,
      weight: 1,
      kind: 'written',
      semester: '12.1',
    );
    expect((await gradesTab.grades()).length, 1);
    await gradesTab.close();
  });

  test('report grade overrides prediction without deleting history', () async {
    final repo = await open('official');
    final wi = await repo.addSubject('WI');
    final sport = await repo.addSubject('Sport', category: 'sport');
    await repo.addGrade(
      subjectId: wi,
      gradeTenths: 17,
      weight: 1,
      kind: 'written',
      semester: '12.1',
    );
    await repo.addGrade(
      subjectId: wi,
      gradeTenths: 23,
      weight: 1,
      kind: 'other',
      semester: '12.1',
    );
    await repo.addGrade(
      subjectId: wi,
      gradeTenths: 60,
      weight: 1,
      kind: 'oral',
      semester: '12.1',
    );
    final history = await repo.grades(subjectId: wi);
    expect(JStudiosSchoolRepository.provisionalAverage(history), 2.0);
    await repo.setReportGrade(subjectId: wi, semester: '12.1', grade: 3);
    await repo.setReportGrade(subjectId: sport, semester: '12.1', grade: 1);
    expect(
      JStudiosSchoolRepository.officialAverage(
        await repo.subjects(),
        await repo.reportGrades(semester: '12.1'),
      ),
      3.0,
    );
    expect((await repo.grades(subjectId: wi)).length, 3);
    await repo.setReportGrade(subjectId: wi, semester: '12.1', grade: 2);
    expect((await repo.reportGrades(semester: '12.1')).length, 2);
    expect(
      (await repo.reportGrades(semester: '12.1'))
          .firstWhere((grade) => grade.subjectId == wi)
          .grade,
      2,
    );
    await repo.close();
  });

  test('official grades are isolated by term and student', () async {
    final julian = await open('julian');
    final other = await open('other');
    final subject = await julian.addSubject('Mathematik');
    await julian.setReportGrade(subjectId: subject, semester: '12.1', grade: 1);
    await julian.setReportGrade(subjectId: subject, semester: '12.2', grade: 2);
    expect((await julian.reportGrades(semester: '12.1')).single.grade, 1);
    expect((await julian.reportGrades(semester: '12.2')).single.grade, 2);
    expect(await other.reportGrades(), isEmpty);
    await julian.close();
    await other.close();
  });

  test('percent grading matches FLB boundaries', () {
    expect(JStudiosSchoolRepository.fromPercent(94), 10);
    expect(JStudiosSchoolRepository.fromPercent(93), 13);
    expect(JStudiosSchoolRepository.fromPercent(90), 13);
    expect(JStudiosSchoolRepository.fromPercent(89), 17);
    expect(JStudiosSchoolRepository.fromPercent(79), 20);
    expect(JStudiosSchoolRepository.fromPercent(49), 40);
    expect(JStudiosSchoolRepository.fromPercent(30), 53);
    expect(JStudiosSchoolRepository.fromPercent(29), 60);
    expect(
      () => JStudiosSchoolRepository.fromPercent(101),
      throwsArgumentError,
    );
  });
}
