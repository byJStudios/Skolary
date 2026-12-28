import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(ffi.sqfliteFfiInit);

  late Directory tempDir;
  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('jstudios_v050_');
  });
  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<JStudiosSchoolRepository> open(String userId) =>
      JStudiosSchoolRepository.open(
        tenantId: 'school-tenant',
        userId: userId,
        rootDirectory: tempDir.path,
        factory: ffi.databaseFactoryFfi,
      );

  test('semester assignment preserves historical references and old snapshot shape', () async {
    final repo = await open('terms');
    final id = await repo.addSubject('Music');
    await repo.addGrade(
      subjectId: id,
      gradeTenths: 17,
      weight: 1,
      kind: 'oral',
      semester: '12.2',
    );
    final before = await repo.exportSyncTables();
    expect(before['subjects']!.single.containsKey('semesters'), isFalse);
    expect((await repo.subjects()).single.availableIn('12.2'), isTrue);
    await repo.updateSubject(
      id,
      name: 'Music',
      category: 'regular',
      semesters: {'11.2', '11.1'},
    );
    await repo.close();
    final reopened = await open('terms');
    final subject = (await reopened.subjects()).single;
    expect(subject.id, id);
    expect(subject.availableIn('11.1'), isTrue);
    expect(subject.availableIn('12.2'), isFalse);
    expect((await reopened.grades()).single.subjectId, id);
    expect(
      (await reopened.exportSyncTables())['subjects']!.single['semesters'],
      '11.1,11.2',
    );
    await reopened.close();
  });

  test('Benutzer erhalten unterschiedliche SQLite-Dateien', () async {
    expect(
      JStudiosSchoolRepository.scopedFileName('tenant', 'alice'),
      isNot(JStudiosSchoolRepository.scopedFileName('tenant', 'bob')),
    );
    expect(
      JStudiosSchoolRepository.scopedFileName('tenant', 'alice'),
      isNot(JStudiosSchoolRepository.scopedFileName('other', 'alice')),
    );
    expect(
      () => JStudiosSchoolRepository.scopedFileName('', 'alice'),
      throwsArgumentError,
    );
  });

  test('Faecher und Noten bleiben nach dem Neustart gespeichert', () async {
    final first = await open('julian');
    final subject = await first.addSubject('Wirtschaftsinformatik');
    await first.addGrade(
      subjectId: subject,
      gradeTenths: 17,
      weight: 2,
      kind: 'written',
    );
    await first.addGrade(
      subjectId: subject,
      gradeTenths: 23,
      weight: 1,
      kind: 'oral',
    );
    await first.close();

    final reopened = await open('julian');
    final subjects = await reopened.subjects();
    final grades = await reopened.grades(subjectId: subject);
    expect(subjects.single.name, 'Wirtschaftsinformatik');
    expect(grades.length, 2);
    expect(
      JStudiosSchoolRepository.weightedAverage(grades),
      closeTo(1.9, 0.001),
    );
    await reopened.close();
  });

  test('Zwei Benutzer haben keine Einsicht in gegenseitige Daten', () async {
    final alice = await open('alice');
    final bob = await open('bob');
    await alice.addSubject('Mathematik');
    expect((await alice.subjects()).length, 1);
    expect(await bob.subjects(), isEmpty);
    await alice.close();
    await bob.close();
  });

  test('Fachloeschung entfernt zugehoerige Noten via Foreign Key', () async {
    final repo = await open('cascade');
    final id = await repo.addSubject('Englisch');
    await repo.addGrade(
      subjectId: id,
      gradeTenths: 20,
      weight: 1,
      kind: 'other',
    );
    await repo.deleteSubject(id);
    expect(await repo.subjects(), isEmpty);
    expect(await repo.grades(), isEmpty);
    await repo.close();
  });

  test('Ungueltige Werte werden vor dem Speichern verworfen', () async {
    final repo = await open('validation');
    final id = await repo.addSubject('Python');
    await expectLater(repo.addSubject('   '), throwsArgumentError);
    await expectLater(
      repo.addGrade(subjectId: id, gradeTenths: 0, weight: 1, kind: 'oral'),
      throwsArgumentError,
    );
    await expectLater(
      repo.addGrade(subjectId: id, gradeTenths: 10, weight: 6, kind: 'oral'),
      throwsArgumentError,
    );
    expect(await repo.grades(), isEmpty);
    await repo.close();
  });
}
