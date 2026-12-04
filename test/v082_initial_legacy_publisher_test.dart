import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_migration_guard.dart';
import 'package:schul_manager_2/data/sync/synthetic_initial_legacy_publisher.dart';

class FixtureCloud implements SyntheticInitialLegacyCloud {
  @override
  String tenantId = 'synthetic-initial-tenant';
  @override
  String user = 'synthetic-initial-user';
  @override
  bool active = true;
  String drive = 'fixture-drive', root = 'fixture-root';
  LegacyVersion? legacy;
  bool hasRevisionEvidence = false;
  bool loseResponse = false, reject = false;
  int creates = 0;
  Future<void> Function()? beforeCommit;
  Future<void> Function()? afterCommit;
  @override
  Future<InitialLegacyInventory> inspect() async => InitialLegacyInventory(
    drive: drive,
    root: root,
    legacy: legacy,
    hasRevisionEvidence: hasRevisionEvidence,
  );
  @override
  Future<void> createOnly({
    required String expectedDrive,
    required String expectedRoot,
    required String raw,
  }) async {
    if (drive != expectedDrive || root != expectedRoot || !active) {
      throw StateError('Scope changed');
    }
    creates++;
    await beforeCommit?.call();
    if (reject ||
        legacy != null ||
        drive != expectedDrive ||
        root != expectedRoot) {
      throw StateError('Conflict or timeout');
    }
    legacy = (itemId: 'legacy-id', etag: '"fixture-v1"', raw: raw);
    await afterCommit?.call();
    if (loseResponse) throw StateError('Lost response after commit');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory dir;
  late SqliteSyncStorage storage;
  late JStudiosSchoolRepository repo;
  late FixtureCloud cloud;
  late String scope, path;
  late bool authorized, quiescent, pending;
  const password = 'Synthetic-Backup-Password-123';
  SyntheticInitialLegacyPublisher publisher() =>
      SyntheticInitialLegacyPublisher(
        cloud: cloud,
        repository: repo,
        storage: storage,
        authorized: () => authorized,
        legacyQuiescent: () => quiescent,
        pendingLegacyWrite: () async => pending,
      );
  Future<Uint8List> backup() => SchoolBackupService(repo).export(password);
  Future<void> reopen() async {
    await storage.close();
    storage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: path,
    );
  }

  setUp(() async {
    cloud = FixtureCloud();
    authorized = quiescent = true;
    pending = false;
    dir = await Directory.systemTemp.createTemp('initial-legacy-fixture-');
    scope = JStudiosSchoolRepository.scopedFileName(
      cloud.tenantId,
      cloud.user,
    ).substring(7, 71);
    path = '${dir.path}/skolary_revision_v1_$scope.sqlite';
    storage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: path,
    );
    repo = await JStudiosSchoolRepository.open(
      tenantId: cloud.tenantId,
      userId: cloud.user,
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    await storage.recordCutoverIntent(scope);
  });
  tearDown(() async {
    await storage.close();
    await repo.close();
    await dir.delete(recursive: true);
  });
  test(
    'empty, existing, historical or unauthorized accounts are not initialized',
    () async {
      final service = publisher();
      expect(await service.inspect(), isNull);
      await repo.addSubject('Synthetic A');
      cloud.legacy = (itemId: 'foreign', etag: 'etag', raw: '{}');
      expect(await service.inspect(), isNull);
      cloud.legacy = null;
      cloud.hasRevisionEvidence = true;
      expect(await service.inspect(), isNull);
      cloud.hasRevisionEvidence = false;
      pending = true;
      expect(await service.inspect(), isNull);
      pending = false;
      quiescent = false;
      expect(await service.inspect(), isNull);
      quiescent = true;
      authorized = false;
      expect(await service.inspect(), isNull);
      expect(cloud.creates, 0);
      expect(await storage.readInitialLegacyAttempt(scope), isNull);
    },
  );
  test('initial publish verifies external backup, creates once and returns anchor only', () async {
    await repo.addSubject('Synthetic A');
    final service = publisher();
    final review = (await service.inspect())!;
    expect(await storage.readInitialLegacyAttempt(scope), isNull);
    final bytes = await backup();
    expect(
      (await service.publish(
        review,
        backup: bytes,
        password: 'wrong-password',
      )).status,
      InitialLegacyStatus.reviewRequired,
    );
    expect(cloud.creates, 0);
    final result = await service.publish(
      review,
      backup: bytes,
      password: password,
    );
    expect(result.status, InitialLegacyStatus.confirmed);
    expect(result.anchor!.fingerprint, review.fingerprint);
    expect(result.anchor!.digest, review.digest);
    expect(cloud.creates, 1);
    expect(await storage.readMigrationJournal(scope), isNull);
    expect(await storage.readBase(scope), isNull);
    expect(await storage.readPendingWrite(scope), isNull);
    expect(await service.inspect(), isNull);
    await reopen();
    expect(
      (await publisher().reconcile()).status,
      InitialLegacyStatus.confirmed,
    );
    expect(cloud.creates, 1);
  });
  test('stale backup and changed drive reject before dispatch', () async {
    await repo.addSubject('Synthetic A');
    final service = publisher();
    final review = (await service.inspect())!;
    final bytes = await backup();
    cloud.drive = 'other-drive';
    expect(
      (await service.publish(review, backup: bytes, password: password)).status,
      InitialLegacyStatus.reviewRequired,
    );
    cloud.drive = review.drive;
    await repo.addSubject('Newer local edit');
    expect(
      (await service.publish(review, backup: bytes, password: password)).status,
      InitialLegacyStatus.reviewRequired,
    );
    expect(cloud.creates, 0);
    expect(await storage.readInitialLegacyAttempt(scope), isNull);
  });
  test('lost response after commit is read back without replay', () async {
    await repo.addSubject('Synthetic A');
    final service = publisher();
    final review = (await service.inspect())!;
    final bytes = await backup();
    cloud.loseResponse = true;
    expect(
      (await service.publish(review, backup: bytes, password: password)).status,
      InitialLegacyStatus.confirmed,
    );
    await reopen();
    expect(
      (await publisher().reconcile()).status,
      InitialLegacyStatus.confirmed,
    );
    expect(cloud.creates, 1);
  });
  test(
    'unconfirmed create without remote bytes never retries, even after restart',
    () async {
      await repo.addSubject('Synthetic A');
      final service = publisher();
      final review = (await service.inspect())!;
      final bytes = await backup();
      cloud.reject = true;
      expect(
        (await service.publish(
          review,
          backup: bytes,
          password: password,
        )).status,
        InitialLegacyStatus.uncertain,
      );
      expect(await storage.readInitialLegacyAttempt(scope), isNotNull);
      await reopen();
      cloud.reject = false;
      final next = publisher();
      expect(await next.inspect(), isNull);
      expect((await next.reconcile()).status, InitialLegacyStatus.uncertain);
      expect(cloud.creates, 1);
    },
  );
  test('competing remote create is never replaced', () async {
    await repo.addSubject('Synthetic A');
    final service = publisher();
    final review = (await service.inspect())!;
    final bytes = await backup();
    cloud.beforeCommit = () async {
      cloud.legacy = (
        itemId: 'competitor',
        etag: 'other',
        raw: 'competing bytes',
      );
    };
    expect(
      (await service.publish(review, backup: bytes, password: password)).status,
      InitialLegacyStatus.competing,
    );
    expect(cloud.legacy!.raw, 'competing bytes');
    expect(cloud.creates, 1);
    expect(await storage.readBase(scope), isNull);
  });
  test(
    'revocation and concurrent local edits do not create a migration base',
    () async {
      await repo.addSubject('Synthetic A');
      final service = publisher();
      final review = (await service.inspect())!;
      final bytes = await backup();
      cloud.afterCommit = () async {
        await repo.addSubject('Edited during request');
        authorized = false;
      };
      expect(
        (await service.publish(
          review,
          backup: bytes,
          password: password,
        )).status,
        InitialLegacyStatus.blocked,
      );
      authorized = true;
      expect(
        (await service.reconcile()).status,
        InitialLegacyStatus.localChanged,
      );
      expect(await storage.readMigrationJournal(scope), isNull);
      expect(await storage.readBase(scope), isNull);
      expect(cloud.creates, 1);
    },
  );
  test('changed root during dispatch cannot receive initial bytes', () async {
    await repo.addSubject('Synthetic A');
    final service = publisher();
    final review = (await service.inspect())!;
    final bytes = await backup();
    cloud.beforeCommit = () async {
      cloud.root = 'different-root';
    };
    expect(
      (await service.publish(review, backup: bytes, password: password)).status,
      InitialLegacyStatus.blocked,
    );
    expect(cloud.legacy, isNull);
    expect(cloud.creates, 1);
    expect(await storage.readInitialLegacyAttempt(scope), isNotNull);
  });
  test('journal cannot claim twice or without durable cutover', () async {
    final otherDir = await dir.createTemp('separate-');
    final otherPath = '${otherDir.path}/skolary_revision_v1_$scope.sqlite';
    final other = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: otherPath,
    );
    try {
      await expectLater(
        other.claimInitialLegacyAttempt(scope, [65]),
        throwsA(isA<Exception>()),
      );
      expect(await other.readInitialLegacyAttempt(scope), isNull);
    } finally {
      await other.close();
    }
    await storage.claimInitialLegacyAttempt(scope, [65]);
    await expectLater(
      storage.claimInitialLegacyAttempt(scope, [66]),
      throwsA(isA<Exception>()),
    );
    expect(await storage.readInitialLegacyAttempt(scope), 'A');
  });
  test('only one concurrent publisher may claim initial creation', () async {
    await repo.addSubject('Synthetic A');
    final a = publisher(), b = publisher();
    final first = (await a.inspect())!, second = (await b.inspect())!;
    final bytes = await backup();
    final entered = Completer<void>(), release = Completer<void>();
    cloud.beforeCommit = () async {
      entered.complete();
      await release.future;
    };
    final running = a.publish(first, backup: bytes, password: password);
    await entered.future.timeout(const Duration(seconds: 30));
    try {
      expect(
        (await b.publish(second, backup: bytes, password: password)).status,
        InitialLegacyStatus.reviewRequired,
      );
    } finally {
      release.complete();
    }
    expect((await running).status, InitialLegacyStatus.confirmed);
    expect(cloud.creates, 1);
  });
}
