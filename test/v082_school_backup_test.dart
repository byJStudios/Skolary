import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/domain/backup/school_backup_codec.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

void main() {
  const password = 'Synthetic backup phrase only';
  late Directory root;
  late JStudiosSchoolRepository source;
  late JStudiosSchoolRepository target;
  late SchoolBackupService writer;
  late SchoolBackupService reader;

  setUpAll(ffi.sqfliteFfiInit);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('skolary_backup_test_');
    Future<JStudiosSchoolRepository> open(String folder) =>
        JStudiosSchoolRepository.open(
          tenantId: 'synthetic-tenant',
          userId: 'synthetic-user',
          rootDirectory: '${root.path}/$folder',
          factory: ffi.databaseFactoryFfi,
        );
    source = await open('source');
    target = await open('target');
    writer = SchoolBackupService(source);
    reader = SchoolBackupService(target);
  });
  tearDown(() async {
    await source.close();
    await target.close();
    await root.delete(recursive: true);
  });

  test(
    'encrypted backup roundtrip requires a verified rescue for replacement',
    () async {
      final subject = await source.addSubject('Synthetic maths');
      await source.addGrade(
        subjectId: subject,
        gradeTenths: 17,
        weight: 2,
        kind: 'written',
      );
      final store = JStudiosV070Store(source);
      await store.ensureDefaultTemplate(defaultName: 'Synthetic week');
      final exported = await writer.export(password);
      expect(await writer.matchesCurrent(exported, password), isTrue);
      expect(await reader.matchesCurrent(exported, password), isFalse);
      final raw = utf8.decode(exported);
      expect(raw, isNot(contains('Synthetic maths')));
      expect(raw, isNot(contains(source.accountScope)));
      expect(raw, isNot(contains('synthetic-user')));
      await target.addSubject('Current record');
      final plan = await reader.prepare(exported, password);
      expect(plan.requiresRescue, isTrue);
      expect((await target.subjects()).single.name, 'Current record');
      await expectLater(reader.restore(plan), throwsStateError);
      await expectLater(
        reader.restore(plan, rescue: exported, rescuePassword: password),
        throwsStateError,
      );
      final rescue = await reader.export(password);
      await reader.restore(plan, rescue: rescue, rescuePassword: password);
      expect((await target.subjects()).single.name, 'Synthetic maths');
      expect((await target.grades()).single.gradeTenths, 17);
      expect(
        JStudiosV080Snapshot(tables: await target.exportSyncTables())
            .fingerprint,
        JStudiosV080Snapshot(tables: await source.exportSyncTables())
            .fingerprint,
      );
      final recovery = await reader.prepare(rescue, password);
      final secondRescue = await reader.export(password);
      await target.addSubject('Concurrent edit');
      await expectLater(
        reader.restore(
          recovery,
          rescue: secondRescue,
          rescuePassword: password,
        ),
        throwsStateError,
      );
      expect(
        (await target.subjects()).map((s) => s.name),
        contains('Concurrent edit'),
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'invalid size, password, account and ciphertext cannot restore data',
    () async {
      await source.addSubject('Synthetic subject');
      final codec = SchoolBackupCodec();
      final bytes = await writer.export(password);
      final tables = JStudiosSchoolRepository.syncTables.toSet();
      await expectLater(
        reader.prepare(Uint8List(0), password),
        throwsFormatException,
      );
      await expectLater(reader.prepare(bytes, 'short'), throwsFormatException);
      await expectLater(
        reader.prepare(bytes, 'Wrong synthetic phrase'),
        throwsFormatException,
      );
      await expectLater(
        codec.decode(
          bytes: bytes,
          accountScope: 'another-account',
          password: password,
          expectedTables: tables,
        ),
        throwsFormatException,
      );
      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final tag = base64Decode(envelope['tag'] as String);
      tag[0] ^= 1;
      envelope['tag'] = base64Encode(tag);
      await expectLater(
        reader.prepare(
          Uint8List.fromList(utf8.encode(jsonEncode(envelope))),
          password,
        ),
        throwsFormatException,
      );
      expect(await target.subjects(), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test('schema validation rejects arbitrary SQL column names and invalid nested schedule data', () async {
    await source.addSubject('Synthetic');
    final store = JStudiosV070Store(source);
    await store.ensureDefaultTemplate(defaultName: 'Synthetic week');
    final current = JStudiosV080Snapshot(
      tables: await target.exportSyncTables(),
    ).fingerprint;
    final tables = await source.exportSyncTables();
    final row = Map<String, Object?>.from(tables['subjects']!.single);
    row['unexpected_column'] = 1;
    final malformed = {
      ...tables,
      'subjects': [row],
    };
    await expectLater(
      target.validateBackupTables(malformed, expectedLocalFingerprint: current),
      throwsFormatException,
    );
    final days = tables['school_schedule_days']!
        .map((r) => Map<String, Object?>.from(r))
        .toList();
    days.first['entries_json'] = 'not-json';
    await expectLater(
      target.validateBackupTables({
        ...tables,
        'school_schedule_days': days,
      }, expectedLocalFingerprint: current),
      throwsFormatException,
    );
    expect(await target.subjects(), isEmpty);
  });
}
