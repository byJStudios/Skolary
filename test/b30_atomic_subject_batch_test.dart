import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  test(
    'Atomic subject batch validates and emits one committed change',
    () async {
      ffi.sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('jstudios_batch_test_');
      final repo = await JStudiosSchoolRepository.open(
        tenantId: 'batch-test',
        userId: 'batch-user',
        rootDirectory: dir.path,
        factory: ffi.databaseFactoryFfiNoIsolate,
      );
      var notifications = 0;
      final sub = repo.changes.listen((_) => notifications++);
      try {
        final ids = await repo.addSubjectsWithInitialGrades([
          (name: ' One ', gradeTenths: 20),
          (name: 'Two', gradeTenths: null),
        ], semester: '12.1');
        expect(ids.length, 2);
        expect(
          (await repo.subjects()).map((item) => item.name),
          containsAll(['One', 'Two']),
        );
        expect((await repo.grades()).single.subjectId, ids.first);
        await Future<void>.delayed(Duration.zero);
        expect(notifications, 1);
        await expectLater(
          repo.addSubjectsWithInitialGrades([
            (name: 'Three', gradeTenths: 10),
            (name: 'Invalid', gradeTenths: 99),
          ], semester: '12.1'),
          throwsArgumentError,
        );
        expect((await repo.subjects()).length, 2);
        await Future<void>.delayed(Duration.zero);
        expect(notifications, 1);
        await expectLater(
          repo.addSubjectsWithInitialGrades([
            (name: 'Would be inserted', gradeTenths: 30),
            (name: 'One', gradeTenths: 40),
          ], semester: '12.1'),
          throwsA(anything),
        );
        expect((await repo.subjects()).length, 2);
        expect((await repo.grades()).length, 1);
        await Future<void>.delayed(Duration.zero);
        expect(notifications, 1);
      } finally {
        await sub.cancel();
        await repo.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
