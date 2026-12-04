import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  setUp(
    () async =>
        root = await Directory.systemTemp.createTemp('school_share_fixture_'),
  );
  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });
  Future<JStudiosSchoolRepository> open(String user) async {
    final repo = await JStudiosSchoolRepository.open(
      tenantId: 'fixture',
      userId: user,
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    addTearDown(repo.close);
    return repo;
  }

  final monday = DateTime(2026, 11, 30);
  test(
    'selective share excludes personal data and imports without overwriting',
    () async {
      final source = await open('source'), dest = await open('dest');
      final src = JStudiosV070Store(source), target = JStudiosV070Store(dest);
      final wi = await source.addSubject('WI'),
          unused = await source.addSubject('BWR');
      await source.addGrade(
        subjectId: wi,
        gradeTenths: 20,
        weight: 1,
        kind: 'written',
        semester: '12.1',
      );
      await src.saveSubjectDefaults(wi, teacher: 'Fixture teacher', room: 'R1');
      await src.saveSubjectLabels(wi, subject: 'W', teacher: 'FT');
      await src.setSubjectColor(wi, 0xffaabbcc);
      await src.ensureDefaultTemplate();
      await src.saveDay(monday, [
        JStudiosV070Slot(
          id: 'src1',
          startMinute: 480,
          endMinute: 540,
          subjectId: wi,
          room: 'R1',
          teacher: 'Fixture teacher',
          note: 'SECRET_SLOT_NOTE',
        ),
      ], onlyThisDate: false);
      await src.saveDay(monday, [
        JStudiosV070Slot(
          id: 'override',
          startMinute: 600,
          endMinute: 660,
          subjectId: unused,
          note: 'SECRET_OVERRIDE',
        ),
      ]);
      await src.saveAssessment(
        JStudiosV074Assessment(
          id: 'src2',
          day: monday,
          fromMinute: 480,
          toMinute: 540,
          subjectId: wi,
          kind: 'exam',
          title: 'Fixture exam',
          notes: 'SECRET_ASSESSMENT_NOTE',
          semester: '12.1',
        ),
      );
      final package = await source.createSchoolShare(
        subjects: true,
        timetable: true,
        assessments: true,
        week: monday,
      );
      final encoded = utf8.decode(package.bytes);
      expect(encoded, isNot(contains('SECRET')));
      expect(encoded, isNot(contains('grade_tenths')));
      expect(encoded, isNot(contains('src1')));
      expect(encoded, isNot(contains('created_at')));
      expect(encoded, isNot(contains('fixture|source')));
      final restricted = await source.createSchoolShare(
        subjects: false,
        timetable: true,
        assessments: false,
        week: monday,
      );
      expect((restricted.data['subjects'] as List).map((s) => s['name']), [
        'WI',
      ]);
      expect((restricted.data['subjects'] as List).single['teacher'], '');
      expect(restricted.data['assessments'], isNull);
      final wiLocal = await dest.addSubject('wi', category: 'sport');
      await dest.addGrade(
        subjectId: wiLocal,
        gradeTenths: 30,
        weight: 1,
        kind: 'oral',
        semester: '12.1',
      );
      await target.ensureDefaultTemplate();
      await target.saveSubjectDefaults(
        wiLocal,
        teacher: 'Own teacher',
        room: 'Own room',
      );
      final active = (await target.templates()).single.id;
      final before = await dest.exportSyncTables();
      final preview = await dest.reviewSchoolShare(
        SchoolSharePackage.decode(package.bytes),
      );
      expect(preview.newSubjects, 1);
      expect(preview.existingSubjects, 1);
      expect(preview.conflicts, ['WI']);
      expect(preview.newAssessments, 1);
      expect(preview.newTimetable, isTrue);
      expect(await dest.exportSyncTables(), before);
      var checks = 0;
      await expectLater(
        dest.importSchoolShare(preview, mayImport: () => ++checks == 1),
        throwsStateError,
      );
      expect(await dest.exportSyncTables(), before);
      await dest.importSchoolShare(preview);
      expect((await dest.grades()).single.gradeTenths, 30);
      expect(
        (await dest.subjects()).firstWhere((s) => s.id == wiLocal).category,
        'sport',
      );
      final rows = await dest.exportSyncTables();
      expect(rows['school_subject_defaults']!.single['teacher'], 'Own teacher');
      expect(
        (await target.templates()).firstWhere((t) => t.isActive).id,
        active,
      );
      final imported = (await target.templates()).singleWhere(
        (t) => !t.isActive,
      );
      await target.activateTemplate(imported.id);
      final slot = (await target.slotsOn(monday)).single;
      expect(slot.subjectId, wiLocal);
      expect(slot.startMinute, 480);
      expect(slot.note, '');
      final assessment = (await target.assessments()).single;
      expect(assessment.subjectId, wiLocal);
      expect(assessment.notes, '');
      final repeated = await dest.reviewSchoolShare(package);
      expect(repeated.newSubjects, 0);
      expect(repeated.newAssessments, 0);
      expect(repeated.skippedAssessments, 1);
      expect(repeated.newTimetable, isFalse);
    },
  );
  test(
    'malicious fields, dangling references and stale review rejected',
    () async {
      final source = await open('source'),
          dest = await open('dest'),
          other = await open('other');
      await source.addSubject('WI');
      final package = await source.createSchoolShare(
        subjects: true,
        timetable: false,
        assessments: false,
        week: monday,
      );
      final extra = package.data..['grades'] = [];
      expect(() => SchoolSharePackage.fromData(extra), throwsFormatException);
      final nested = package.data;
      (nested['subjects'] as List).single['signature'] = 'not allowed';
      expect(() => SchoolSharePackage.fromData(nested), throwsFormatException);
      final unknown = package.data;
      unknown['assessments'] = [
        {
          'day': '2026-11-30',
          'start': 480,
          'end': 540,
          'subject': 200,
          'kind': 'exam',
          'title': 'Fixture',
          'semester': '12.1',
        },
      ];
      expect(() => SchoolSharePackage.fromData(unknown), throwsFormatException);
      expect(
        () => SchoolSharePackage.decode(Uint8List(0)),
        throwsFormatException,
      );
      final review = await dest.reviewSchoolShare(package);
      await expectLater(other.importSchoolShare(review), throwsStateError);
      await dest.addSubject('Changed locally');
      await expectLater(dest.importSchoolShare(review), throwsStateError);
      expect((await dest.subjects()).single.name, 'Changed locally');
      expect(await other.subjects(), isEmpty);
    },
  );
}
