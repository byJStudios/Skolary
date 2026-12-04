import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/data/sync/revision_migration_publisher.dart';
import 'package:schul_manager_2/data/sync/revision_archive_publisher.dart';
import 'package:schul_manager_2/data/sync/revision_epoch_publisher.dart';
import 'package:schul_manager_2/domain/sync/revision_epoch_seal.dart';
import 'package:schul_manager_2/data/sync/revision_startup_policy.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/data/sync/revision_sync_session_controller.dart';
import 'package:schul_manager_2/data/sync/revision_owned_session.dart';
import 'package:schul_manager_2/domain/sync/revision_migration_anchor.dart';
import 'package:schul_manager_2/domain/sync/revision_history_checkpoint.dart';
import 'package:schul_manager_2/domain/sync/revision_legacy_drift_review.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

import 'support/revision_probe_cloud.dart';

const identity = MicrosoftUser(
  tenantId: 'fixture-tenant',
  id: 'fixture-user',
  email: 'account@example.invalid',
  displayName: 'Fixture',
);
const legacyName = 'school-records-v080-v1.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory dir;
  late SqliteSyncStorage storage;
  late JStudiosSchoolRepository repo;
  late RevisionProbeCloud fixture;
  late bool active, paused, authorized, pending;
  final scope = JStudiosSchoolRepository.scopedFileName(
    identity.tenantId,
    identity.id,
  ).substring(7, 71);
  RevisionAccountSyncPreview open({bool allowInitialPublication = true}) =>
      RevisionAccountSyncPreview(
        identity: identity,
        client: fixture.client,
        token: 'synthetic-revision-token',
        sessionActive: () => active,
        legacyQuiescent: () => paused,
        cutoverAuthorized: () => authorized,
        repository: repo,
        storage: storage,
        pendingLegacyWrite: () async => pending,
        allowInitialPublication: allowInitialPublication,
      );
  Future<void> writeLegacy() async {
    fixture.files[legacyName] = JStudiosV080CloudDocument(
      tenantId: identity.tenantId,
      userId: identity.id,
      writer: 'fixture-legacy',
      writtenAt: DateTime.utc(2026),
      snapshot: JStudiosV080Snapshot(tables: await repo.exportSyncTables()),
    ).toJson();
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('account-preview-');
    storage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
    );
    repo = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    fixture = RevisionProbeCloud(
      '1234567890abcdef1234567890abcdef',
      accountUser: identity.id,
      productionNamespace: true,
      genesisMode: RevisionEpochPublisher.accountPreviewEnabled,
    );
    active = paused = authorized = true;
    pending = false;
    await repo.addSubject('Synthetic A');
    await writeLegacy();
  });
  tearDown(() async {
    await storage.close();
    await repo.close();
    fixture.client.close();
    await dir.delete(recursive: true);
  });
  if (!RevisionAccountSyncPreview.enabled) {
    test('normal release cannot construct writable account preview', () {
      expect(open, throwsUnsupportedError);
      expect(fixture.requests, 0);
    });
    return;
  }
  if (RevisionAccountSyncPreview.preflightOnly) {
    test(
      'preflight permits inspection but not migration or replica attachment',
      () async {
        final session = open();
        final original = Map<String, String>.of(fixture.files);
        final review = await session.inspect();
        expect(review.status, RevisionMigrationStatus.readyForReview);
        expect(
          await session.publish(review),
          MigrationPublicationStatus.reviewRequired,
        );
        expect(
          await session.attach(writer: 'fixture', mayImport: () => true),
          isNull,
        );
        expect(fixture.files, original);
        expect(fixture.attempts, isEmpty);
        expect(await storage.readBase(scope), isNull);
        expect(await storage.readPendingWrite(scope), isNull);
        session.revoke();
      },
    );
    return;
  }
  test(
    'join-only native session cannot publish the initial migration',
    () async {
      final session = open(allowInitialPublication: false);
      final original = Map<String, String>.of(fixture.files);
      final review = await session.inspect();
      expect(review.status, RevisionMigrationStatus.readyForReview);
      expect(
        await session.publish(review),
        MigrationPublicationStatus.reviewRequired,
      );
      expect(fixture.files, original);
      expect(fixture.attempts, isEmpty);
      session.revoke();
    },
  );

  test(
    'explicit compile gates still require live authorization and legacy pause',
    () {
      paused = false;
      expect(open, throwsUnsupportedError);
      paused = true;
      authorized = false;
      expect(open, throwsUnsupportedError);
      expect(fixture.requests, 0);
    },
  );
  if (RevisionEpochPublisher.accountPreviewEnabled &&
      RevisionStartupPolicy.approvedScope == 'school_$scope.sqlite') {
    for (final merge in [false, true]) {
      test(
        'reviewed ${merge ? 'merge' : 'local append'} recovery uses exact immutable bytes',
        () async {
          final s = open();
          const password = 'Synthetic-normal-recovery-password';
          try {
            final idA = (await repo.subjects()).single.id;
            final idB = await repo.addSubject('Synthetic B');
            await writeLegacy();
            expect(
              await s.publish(await s.inspect()),
              MigrationPublicationStatus.complete,
            );
            final replica = (await s.attach(
              writer: 'fixture',
              mayImport: () => true,
            ))!;
            expect((await replica.run()).status, RevisionReplicaStatus.current);
            final rootId =
                (jsonDecode((await storage.readBase(scope))!) as Map)['base']
                    as String;
            if (merge) {
              final initial = await repo.exportSyncTables();
              for (final (id, name) in [(idA, 'Remote A'), (idB, 'Remote B')]) {
                await repo.updateSubject(id, name: name, category: 'regular');
                final snap = JStudiosV080Snapshot(
                  tables: await repo.exportSyncTables(),
                );
                final branch = SyncRevision.create(
                  JStudiosV080CloudDocument(
                    tenantId: identity.tenantId,
                    userId: identity.id,
                    snapshot: snap,
                    writer: 'branch-fixture',
                    writtenAt: DateTime.utc(2026, 2, id),
                  ),
                  [rootId],
                );
                fixture.files[fixture.name(branch.id)] = branch.raw;
                await repo.importSyncTables(
                  initial,
                  expectedLocalFingerprint: snap.fingerprint,
                );
              }
            } else {
              await repo.updateSubject(
                idA,
                name: 'Local edit',
                category: 'regular',
              );
            }
            final before = Map.of(fixture.files);
            fixture.rejectCommit = true;
            expect((await replica.run()).status, RevisionReplicaStatus.pending);
            fixture.rejectCommit = false;
            final pending = (await storage.readPendingWrite(scope))!;
            expect(jsonDecode(pending)['kind'], merge ? 'merge' : 'local');
            final review = await replica.inspectPending();
            expect(review.retryTicket, isNotNull);
            final attempts = Map.of(fixture.attempts);
            expect(
              (await replica.retryPending(
                ticket: review.retryTicket!,
                backup: await SchoolBackupService(repo).export(password),
                password: password,
              )).status,
              RevisionReplicaStatus.pending,
            );
            final name = fixture.name(review.revisionId!);
            expect(fixture.files[name], jsonDecode(pending)['revision']);
            attempts[name] = attempts[name]! + 1;
            expect(fixture.attempts, attempts);
            for (final entry in before.entries) {
              expect(fixture.files[entry.key], entry.value);
            }
            expect(await storage.readPendingWrite(scope), pending);
            expect((await replica.inspectPending()).retryTicket, isNull);
            expect(
              (await replica.run()).status,
              RevisionReplicaStatus.published,
            );
            if (merge) {
              expect(
                (await replica.run()).status,
                RevisionReplicaStatus.received,
              );
            }
            expect((await replica.run()).status, RevisionReplicaStatus.current);
            expect(
              (await repo.subjects()).map((x) => x.name).toSet(),
              merge ? {'Remote A', 'Remote B'} : {'Local edit', 'Synthetic B'},
            );
            expect(fixture.attempts, attempts);
            expect(
              await storage.readRevisionRetry(scope, review.revisionId!),
              isNotNull,
            );
          } finally {
            await s.revokeAndDrain();
          }
        },
      );
    }

    test(
      'reviewed local append recovery refuses local and remote divergence',
      () async {
        final s = open();
        const password = 'Synthetic-retry-password';
        try {
          expect(
            await s.publish(await s.inspect()),
            MigrationPublicationStatus.complete,
          );
          final replica = (await s.attach(
            writer: 'fixture',
            mayImport: () => true,
          ))!;
          expect((await replica.run()).status, RevisionReplicaStatus.current);
          final original = (await repo.subjects()).single;
          await repo.updateSubject(
            original.id,
            name: 'Pending local edit',
            category: 'regular',
          );
          fixture.rejectCommit = true;
          expect((await replica.run()).status, RevisionReplicaStatus.pending);
          fixture.rejectCommit = false;
          final review = await replica.inspectPending();
          final ticket = review.retryTicket!;
          final before = Map.of(fixture.attempts);
          final tables = await repo.exportSyncTables();
          final backup = await SchoolBackupService(repo).export(password);
          await repo.updateSubject(
            original.id,
            name: 'New local edit',
            category: 'regular',
          );
          expect((await replica.inspectPending()).retryTicket, isNull);
          expect(
            (await replica.retryPending(
              ticket: ticket,
              backup: backup,
              password: password,
            )).status,
            RevisionReplicaStatus.blocked,
          );
          await repo.importSyncTables(
            tables,
            expectedLocalFingerprint: JStudiosV080Snapshot(
              tables: await repo.exportSyncTables(),
            ).fingerprint,
          );
          expect((await replica.inspectPending()).retryTicket, ticket);
          final lineage = await storage.readBase(scope);
          final pendingRaw = await storage.readPendingWrite(scope);
          expect(
            await storage.readRevisionRetry(scope, review.revisionId!),
            isNull,
          );
          final rootId = (jsonDecode(lineage!) as Map)['base'] as String;
          final root = SyncRevision.parse(
            fixture.files[fixture.name(rootId)]!,
            expectedId: rootId,
            tenant: identity.tenantId,
            user: identity.id,
            tables: JStudiosV080SafeMerger.keys.keys.toSet(),
          );
          final remote = SyncRevision.create(
            JStudiosV080CloudDocument(
              tenantId: identity.tenantId,
              userId: identity.id,
              snapshot: root.document.snapshot,
              writer: 'remote-fixture',
              writtenAt: DateTime.utc(2026, 2, 1),
            ),
            [root.id],
          );
          fixture.files[fixture.name(remote.id)] = remote.raw;
          expect((await replica.inspectPending()).retryTicket, isNull);
          expect(
            (await replica.retryPending(
              ticket: ticket,
              backup: backup,
              password: password,
            )).status,
            RevisionReplicaStatus.blocked,
          );
          expect(await storage.readPendingWrite(scope), pendingRaw);
          expect(
            await storage.readRevisionRetry(scope, review.revisionId!),
            isNull,
          );
          expect(fixture.attempts, before);
        } finally {
          await s.revokeAndDrain();
        }
      },
    );

    test('migrated account carries two missed epochs and retries through controller', () async {
      final s = open();
      final otherRepo = await JStudiosSchoolRepository.open(
        tenantId: identity.tenantId,
        userId: identity.id,
        rootDirectory: '${dir.path}/offline-carry',
        factory: ffi.databaseFactoryFfi,
      );
      final otherStorage = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath:
            '${dir.path}/offline-carry/skolary_revision_v1_$scope.sqlite',
      );
      RevisionAccountSyncPreview second() => RevisionAccountSyncPreview(
        identity: identity,
        client: fixture.client,
        token: 'synthetic-revision-token',
        sessionActive: () => active,
        legacyQuiescent: () => paused,
        cutoverAuthorized: () => authorized,
        repository: otherRepo,
        storage: otherStorage,
        pendingLegacyWrite: () async => pending,
        allowInitialPublication: false,
      );
      final j = second();
      RevisionSyncSessionController? center;
      const password = 'Synthetic-multi-retry-password';
      try {
        final idA = (await repo.subjects()).single.id;
        final idB = await repo.addSubject('Synthetic B');
        await writeLegacy();
        expect(
          await s.publish(await s.inspect()),
          MigrationPublicationStatus.complete,
        );
        final a = (await s.attach(
          writer: 'migration-A',
          mayImport: () => true,
        ))!;
        expect(
          await j.adoptExisting(await j.inspectExisting()),
          MigrationPublicationStatus.complete,
        );
        final b = (await j.attach(
          writer: 'migration-B',
          mayImport: () => true,
        ))!;
        expect((await b.run()).status, RevisionReplicaStatus.received);
        await repo.updateSubject(
          idA,
          name: 'Cloud change',
          category: 'regular',
        );
        expect((await a.run()).status, RevisionReplicaStatus.published);
        await otherRepo.updateSubject(
          idB,
          name: 'Offline change',
          category: 'regular',
        );
        expect(
          await s.publishArchive((await s.inspectCheckpoint()).checkpoint!),
          RevisionArchiveStatus.complete,
        );
        final one = (await s.inspectEpoch())!;
        expect(
          await s.confirmEpoch(
            one,
            await SchoolBackupService(repo).export(password),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        await repo.addSubject('Intermediate change');
        expect((await a.run()).status, RevisionReplicaStatus.published);
        expect(
          await s.publishArchive((await s.inspectCheckpoint()).checkpoint!),
          RevisionArchiveStatus.complete,
        );
        final two = (await s.inspectEpoch())!;
        expect(
          await s.confirmEpoch(
            two,
            await SchoolBackupService(repo).export(password),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        final before = Map.of(fixture.files);
        final review = (await j.inspectEpochCarry(one))!;
        expect(review.status, EpochCarryStatus.mergeCandidate);
        final backup = await SchoolBackupService(otherRepo).export(password);
        fixture.rejectCommit = true;
        expect(
          await j.confirmEpoch(
            one,
            backup,
            password,
            carryTicket: review.ticket,
          ),
          EpochPublicationStatus.carryPending,
        );
        fixture.rejectCommit = false;
        await j.revokeAndDrain();
        center = RevisionSyncSessionController(
          session: second(),
          writer: 'migration-recovery',
        );
        await center.attach();
        expect(center.attached, isTrue);
        expect(center.epochAvailable, isFalse);
        expect(center.enabled, isFalse);
        await center.inspectPending();
        expect(center.canRetryPending, isTrue);
        final ticket = center.pending!.retryTicket!;
        final attempts = Map.of(fixture.attempts);
        final id = center.pending!.revisionId!;
        await center.confirmPendingRetry('wrong-ticket', backup, password);
        expect(fixture.attempts, attempts);
        await center.confirmPendingRetry(ticket, backup, password);
        expect(center.enabled, isFalse);
        expect(center.canRetryPending, isFalse);
        expect(center.pending!.status, RevisionPendingStatus.receiveReady);
        final target = attempts.keys.singleWhere((name) => name.contains(id));
        expect(target, contains(two.successorRoot));
        attempts[target] = attempts[target]! + 1;
        expect(fixture.attempts, attempts);
        expect((await otherRepo.subjects()).map((x) => x.name).toSet(), {
          'Synthetic A',
          'Offline change',
        });
        for (final entry in before.entries) {
          expect(fixture.files[entry.key], entry.value);
        }
        expect(
          await otherStorage.readEpochAdoption(scope, one.predecessor),
          isNotNull,
        );
        expect(
          await otherStorage.readEpochAdoption(scope, two.predecessor),
          isNotNull,
        );
        expect(await otherStorage.readRevisionRetry(scope, id), isNotNull);
        await center.session.revokeAndDrain();
        center.dispose();
        center = null;
        final finalSession = second();
        try {
          final replica = (await finalSession.attach(
            writer: 'migration-tail',
            mayImport: () => true,
          ))!;
          expect((await replica.run()).status, RevisionReplicaStatus.received);
          expect((await otherRepo.subjects()).map((x) => x.name).toSet(), {
            'Cloud change',
            'Offline change',
            'Intermediate change',
          });
          expect(fixture.attempts, attempts);
        } finally {
          await finalSession.revokeAndDrain();
        }
      } finally {
        await center?.session.revokeAndDrain();
        center?.dispose();
        await j.revokeAndDrain();
        await s.revokeAndDrain();
        await otherStorage.close();
        await otherRepo.close();
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('new device joins migrated account after rotation and reopens before receive', () async {
      final s = open();
      final otherRepo = await JStudiosSchoolRepository.open(
        tenantId: identity.tenantId,
        userId: identity.id,
        rootDirectory: '${dir.path}/post-seal-join',
        factory: ffi.databaseFactoryFfi,
      );
      final otherStorage = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath:
            '${dir.path}/post-seal-join/skolary_revision_v1_$scope.sqlite',
      );
      RevisionAccountSyncPreview second() => RevisionAccountSyncPreview(
        identity: identity,
        client: fixture.client,
        token: 'synthetic-revision-token',
        sessionActive: () => active,
        legacyQuiescent: () => paused,
        cutoverAuthorized: () => authorized,
        repository: otherRepo,
        storage: otherStorage,
        pendingLegacyWrite: () => Future.value(pending),
        allowInitialPublication: false,
      );
      final j = second();
      RevisionAccountSyncPreview? reopened;
      const password = 'Synthetic-legacy-join-password';
      try {
        expect(
          await s.publish(await s.inspect()),
          MigrationPublicationStatus.complete,
        );
        final a = (await s.attach(
          writer: 'fixture-legacy-A',
          mayImport: () => true,
        ))!;
        expect(
          await s.publishArchive((await s.inspectCheckpoint()).checkpoint!),
          RevisionArchiveStatus.complete,
        );
        final seal = (await s.inspectEpoch())!;
        expect(
          await s.confirmEpoch(
            seal,
            await SchoolBackupService(repo).export(password),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        await repo.addSubject('New generation');
        expect((await a.run()).status, RevisionReplicaStatus.published);
        final cp2 = (await s.inspectCheckpoint()).checkpoint!;
        expect(await s.publishArchive(cp2), RevisionArchiveStatus.complete);
        final seal2 = (await s.inspectEpoch())!;
        expect(
          await s.confirmEpoch(
            seal2,
            await SchoolBackupService(repo).export(password),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        final attempts = Map<String, int>.of(fixture.attempts);
        final legacy = fixture.files[legacyName];
        final review = await j.inspectExisting();
        expect(review.status, RevisionJoinStatus.readyEmpty);
        expect(
          await j.adoptExisting(review),
          MigrationPublicationStatus.complete,
        );
        expect(
          await j.attach(writer: 'legacy-join', mayImport: () => false),
          isNotNull,
        );
        final observed = (await j.inspectEpoch())!;
        expect(
          (await j.inspectEpochCarry(observed))!.status,
          EpochCarryStatus.receiveReady,
        );
        expect(
          await j.confirmEpoch(
            observed,
            await SchoolBackupService(otherRepo).export(password),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        expect(await otherRepo.subjects(), isEmpty);
        expect(j.epochAvailable, isTrue);
        await j.revokeAndDrain();
        reopened = second();
        final middle = (await reopened.attach(
          writer: 'legacy-intermediate',
          mayImport: () => true,
        ))!;
        expect((await middle.run()).status, RevisionReplicaStatus.blocked);
        final observed2 = (await reopened.inspectEpoch())!;
        expect(observed2.id, seal2.id);
        expect(
          (await reopened.inspectEpochCarry(observed2))!.status,
          EpochCarryStatus.receiveReady,
        );
        expect(
          await reopened.confirmEpoch(
            observed2,
            await SchoolBackupService(otherRepo).export(password),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        expect(reopened.epochAvailable, isFalse);
        expect(await otherRepo.subjects(), isEmpty);
        expect(fixture.attempts, attempts);
        await reopened.revokeAndDrain();
        reopened = second();
        var mayImport = false;
        final b = (await reopened.attach(
          writer: 'legacy-join-reopen',
          mayImport: () => mayImport,
        ))!;
        expect((await b.run()).status, RevisionReplicaStatus.paused);
        expect(await otherRepo.subjects(), isEmpty);
        mayImport = true;
        expect((await b.run()).status, RevisionReplicaStatus.received);
        expect((await otherRepo.subjects()).map((x) => x.name).toSet(), {
          'Synthetic A',
          'New generation',
        });
        expect(fixture.attempts, attempts);
        expect(fixture.files[legacyName], legacy);
      } finally {
        await reopened?.revokeAndDrain();
        await j.revokeAndDrain();
        await s.revokeAndDrain();
        await otherStorage.close();
        await otherRepo.close();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
      'legacy migration rotates and reopens its preserved predecessor receipt',
      () async {
        final s = open();
        RevisionAccountSyncPreview? reopened;
        const password = 'Synthetic-legacy-epoch-password';
        try {
          expect(
            await s.publish(await s.inspect()),
            MigrationPublicationStatus.complete,
          );
          final old = (await s.attach(
            writer: 'fixture-legacy',
            mayImport: () => true,
          ))!;
          expect((await old.run()).status, RevisionReplicaStatus.current);
          final cp = (await s.inspectCheckpoint()).checkpoint!;
          expect(await s.publishArchive(cp), RevisionArchiveStatus.complete);
          final seal = (await s.inspectEpoch())!;
          final backup = await SchoolBackupService(repo).export(password);
          final previous = Map<String, String>.of(fixture.files);
          expect(
            await s.confirmEpoch(seal, backup, password),
            EpochPublicationStatus.complete,
          );
          for (final e in previous.entries) {
            expect(fixture.files[e.key], e.value);
          }
          expect(s.epochAdopted, isTrue);
          await s.revokeAndDrain();
          await storage.close();
          storage = await SqliteSyncStorage.openRevision(
            factory: ffi.databaseFactoryFfi,
            scope: scope,
            databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
          );
          reopened = open();
          final next = (await reopened.attach(
            writer: 'fixture-reopen',
            mayImport: () => true,
          ))!;
          expect(reopened.epochAdopted, isTrue);
          await repo.addSubject('After legacy rotation');
          expect((await next.run()).status, RevisionReplicaStatus.published);
          expect(fixture.files[legacyName], previous[legacyName]);
          expect(fixture.attempts.values, everyElement(1));
          final receipt = await storage.readEpochAdoption(
            scope,
            seal.predecessor,
          );
          expect(reopened.epochAvailable, isTrue);
          final nextCheckpoint =
              (await reopened.inspectCheckpoint()).checkpoint!;
          expect(nextCheckpoint.root, seal.successorRoot);
          expect(
            await reopened.publishArchive(nextCheckpoint),
            RevisionArchiveStatus.complete,
          );
          final nextSeal = (await reopened.inspectEpoch())!;
          final preserved = Map.of(fixture.files);
          fixture.loseCommitResponse = true;
          expect(
            await reopened.confirmEpoch(
              nextSeal,
              await SchoolBackupService(repo).export(password),
              password,
            ),
            EpochPublicationStatus.complete,
          );
          fixture.loseCommitResponse = false;
          expect(reopened.epochAvailable, isFalse);
          expect(await reopened.inspectEpoch(), isNull);
          expect(
            await storage.readEpochAdoption(scope, seal.predecessor),
            receipt,
          );
          expect(
            await storage.readEpochAdoption(scope, nextSeal.predecessor),
            isNotNull,
          );
          for (final entry in preserved.entries) {
            expect(fixture.files[entry.key], entry.value);
          }
          await reopened.revokeAndDrain();
          reopened = open();
          final tail = (await reopened.attach(
            writer: 'fixture-tail',
            mayImport: () => true,
          ))!;
          expect(reopened.epochAvailable, isFalse);
          expect((await tail.run()).status, RevisionReplicaStatus.current);
          await repo.addSubject('After second rotation');
          expect((await tail.run()).status, RevisionReplicaStatus.published);
          expect(fixture.attempts.values, everyElement(1));
          await reopened.revokeAndDrain();
          // A complete late predecessor appears while the client is offline.
          final oldHead = SyncRevision.parse(
            previous[fixture.name(cp.head)]!,
            expectedId: cp.head,
            tenant: identity.tenantId,
            user: identity.id,
            tables: JStudiosV080SafeMerger.keys.keys.toSet(),
          );
          final late = SyncRevision.create(
            JStudiosV080CloudDocument(
              tenantId: identity.tenantId,
              userId: identity.id,
              snapshot: oldHead.document.snapshot,
              writer: 'late-offline-fixture',
              writtenAt: DateTime.utc(2026, 1, 2),
            ),
            [oldHead.id],
          );
          fixture.files[fixture.name(late.id)] = late.raw;
          final attempts = Map.of(fixture.attempts);
          reopened = open();
          expect(
            await reopened.attach(
              writer: 'fixture-drift',
              mayImport: () => true,
            ),
            isNull,
          );
          expect(
            await storage.readEpochFence(scope, seal.predecessor, 'blocked'),
            'skolary-epoch-fence-v1:blocked:${seal.id}',
          );
          expect(fixture.files[fixture.name(late.id)], late.raw);
          await reopened.revokeAndDrain();
          // Fixture-only removal models remote restoration, never production deletion.
          fixture.files.remove(fixture.name(late.id));
          await storage.close();
          storage = await SqliteSyncStorage.openRevision(
            factory: ffi.databaseFactoryFfi,
            scope: scope,
            databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
          );
          reopened = open();
          expect(
            await reopened.attach(
              writer: 'fixture-restored',
              mayImport: () => true,
            ),
            isNull,
          );
          expect(fixture.attempts, attempts);
        } finally {
          await reopened?.revokeAndDrain();
          await s.revokeAndDrain();
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  if (RevisionEpochPublisher.accountPreviewEnabled &&
      RevisionStartupPolicy.approvedScope == 'school_$scope.sqlite') {
    test(
      'orphan durable epoch marker refuses account attachment without writes',
      () async {
        final s = open();
        try {
          expect(
            await s.publish(await s.inspect()),
            MigrationPublicationStatus.complete,
          );
          await storage.recordEpochFence(scope, 'f' * 64, 'observed', 'a' * 64);
          final before = Map.of(fixture.files);
          final attempts = Map.of(fixture.attempts);
          expect(
            await s.attach(writer: 'fixture-orphan', mayImport: () => true),
            isNull,
          );
          expect(fixture.files, before);
          expect(fixture.attempts, attempts);
          expect(
            await storage.readEpochFence(scope, 'f' * 64, 'observed'),
            isNotNull,
          );
        } finally {
          await s.revokeAndDrain();
        }
      },
    );
  }

  if (RevisionEpochPublisher.accountPreviewEnabled &&
      RevisionStartupPolicy.approvedScope == 'school_$scope.sqlite') {
    test('observed incomplete seal stays fenced after disappearance', () async {
      final s = open();
      RevisionAccountSyncPreview? reopened;
      try {
        expect(
          await s.publish(await s.inspect()),
          MigrationPublicationStatus.complete,
        );
        final replica = (await s.attach(
          writer: 'fixture',
          mayImport: () => true,
        ))!;
        expect((await replica.run()).status, RevisionReplicaStatus.current);
        final cp = (await s.inspectCheckpoint()).checkpoint!;
        expect(await s.publishArchive(cp), RevisionArchiveStatus.complete);
        final seal = (await s.inspectEpoch())!;
        final sealName = 'skolary-epoch-v1-seal-${seal.predecessor}.json';
        fixture.files.remove('${fixture.archivePrefix}index-${cp.id}.json');
        var reads = 0;
        fixture.beforeNamedRead = (name) {
          if (name == sealName && ++reads == 2) {
            // First active-slot check sees vacancy; the full chain sees
            // the new seal but cannot verify its missing archive.
            fixture.files[sealName] = seal.encode();
          }
        };
        await repo.addSubject('Local pending edit');
        final attempts = Map.of(fixture.attempts);
        expect((await replica.run()).status, RevisionReplicaStatus.blocked);
        expect(
          await storage.readEpochFence(scope, seal.predecessor, 'observed'),
          'skolary-epoch-fence-v1:observed:${seal.id}',
        );
        fixture.beforeNamedRead = null;
        expect(reads, greaterThanOrEqualTo(2));
        fixture.files.remove(sealName);
        await s.revokeAndDrain();
        reopened = open();
        expect(
          await reopened.attach(
            writer: 'fixture-reopen',
            mayImport: () => true,
          ),
          isNull,
        );
        expect(fixture.attempts, attempts);
        expect((await repo.subjects()).length, 2);
      } finally {
        await reopened?.revokeAndDrain();
        await s.revokeAndDrain();
      }
    });
  }

  test(
    'archive preflight refuses a consumed missing copy before any PUT',
    () async {
      final session = open();
      try {
        expect(
          await session.publish(await session.inspect()),
          MigrationPublicationStatus.complete,
        );
        final replica = (await session.attach(
          writer: 'fixture',
          mayImport: () => true,
        ))!;
        await repo.addSubject('Synthetic B');
        expect((await replica.run()).status, RevisionReplicaStatus.published);
        final checkpoint = (await session.inspectCheckpoint()).checkpoint!;
        expect(checkpoint.sizes.length, 2);
        final consumed = checkpoint.sizes.keys.last;
        expect(
          await storage.claimArchiveAttempt(
            scope,
            'revision',
            consumed,
            expectedBase: await storage.readBase(scope),
          ),
          isTrue,
        );
        final attempts = Map.of(fixture.attempts);
        final files = Map.of(fixture.files);
        expect(
          await session.publishArchive(checkpoint),
          RevisionArchiveStatus.unconfirmed,
        );
        expect(fixture.attempts, attempts);
        expect(fixture.files, files);
      } finally {
        await session.revokeAndDrain();
      }
    },
  );

  test('archive copies exact history and publishes index last; live history stays intact', () async {
    final session = open();
    expect(
      await session.publish(await session.inspect()),
      MigrationPublicationStatus.complete,
    );
    final replica = (await session.attach(
      writer: 'fixture',
      mayImport: () => true,
    ))!;
    await repo.addSubject('Synthetic B');
    expect((await replica.run()).status, RevisionReplicaStatus.published);
    expect((await replica.run()).status, RevisionReplicaStatus.current);
    final checkpoint = (await session.inspectCheckpoint()).checkpoint!;
    final original = Map<String, String>.of(fixture.files);
    final index = '${fixture.archivePrefix}index-${checkpoint.id}.json';
    expect(
      await session.publishArchive(checkpoint),
      RevisionArchiveStatus.complete,
    );
    expect(fixture.files[index], checkpoint.encode());
    expect(fixture.attempts.keys.last, index);
    for (final entry in original.entries) {
      expect(fixture.files[entry.key], entry.value);
    }
    for (final id in checkpoint.sizes.keys) {
      expect(
        fixture.files['${fixture.archivePrefix}revision-$id.json'],
        original[fixture.name(id)],
      );
    }
    final attempts = Map<String, int>.of(fixture.attempts);
    expect(
      await session.publishArchive(checkpoint),
      RevisionArchiveStatus.complete,
    );
    expect(fixture.attempts, attempts);
    fixture.files.remove(
      '${fixture.archivePrefix}revision-${checkpoint.root}.json',
    );
    expect(
      await session.publishArchive(checkpoint),
      RevisionArchiveStatus.blocked,
    );
    expect(fixture.attempts, attempts);
    session.revoke();
  });

  test('ambiguous archive copy is not replayed after reopen', () async {
    final session = open();
    expect(
      await session.publish(await session.inspect()),
      MigrationPublicationStatus.complete,
    );
    final checkpoint = (await session.inspectCheckpoint()).checkpoint!;
    fixture.rejectCommit = true;
    expect(
      await session.publishArchive(checkpoint),
      RevisionArchiveStatus.unconfirmed,
    );
    final attempts = Map<String, int>.of(fixture.attempts);
    session.revoke();
    await storage.close();
    storage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
    );
    fixture.rejectCommit = false;
    final resumed = open();
    expect(
      await resumed.publishArchive(checkpoint),
      RevisionArchiveStatus.unconfirmed,
    );
    expect(fixture.attempts, attempts);
    expect(
      fixture.files.containsKey(
        '${fixture.archivePrefix}index-${checkpoint.id}.json',
      ),
      isFalse,
    );
  });

  test('lost archive responses recover by exact readback; stale review cannot publish', () async {
    final session = open();
    expect(
      await session.publish(await session.inspect()),
      MigrationPublicationStatus.complete,
    );
    final replica = (await session.attach(
      writer: 'fixture',
      mayImport: () => true,
    ))!;
    final checkpoint = (await session.inspectCheckpoint()).checkpoint!;
    await repo.addSubject('Synthetic B');
    final attempts = Map<String, int>.of(fixture.attempts);
    expect(
      await session.publishArchive(checkpoint),
      RevisionArchiveStatus.stale,
    );
    expect(fixture.attempts, attempts);
    expect((await replica.run()).status, RevisionReplicaStatus.published);
    expect((await replica.run()).status, RevisionReplicaStatus.current);
    final current = (await session.inspectCheckpoint()).checkpoint!;
    fixture.loseCommitResponse = true;
    expect(
      await session.publishArchive(current),
      RevisionArchiveStatus.complete,
    );
    expect(fixture.attempts.values, everyElement(1));
  });

  test('archive publication excludes local replica operations and rejects changed snapshot', () async {
    final session = open();
    expect(
      await session.publish(await session.inspect()),
      MigrationPublicationStatus.complete,
    );
    final replica = (await session.attach(
      writer: 'fixture',
      mayImport: () => true,
    ))!;
    final checkpoint = (await session.inspectCheckpoint()).checkpoint!;
    fixture.beforePut = () async {
      expect((await replica.run()).status, RevisionReplicaStatus.paused);
      await repo.addSubject('Late edit');
    };
    expect(
      await session.publishArchive(checkpoint),
      RevisionArchiveStatus.stale,
    );
    expect(
      fixture.files.containsKey(
        '${fixture.archivePrefix}index-${checkpoint.id}.json',
      ),
      isFalse,
    );
    expect((await repo.subjects()).length, 2);
  });

  test('renewable bearer validates identity and revocation drains in-flight preflight', () async {
    final token = Completer<String>();
    final started = Completer<void>();
    final session = RevisionAccountSyncPreview(
      identity: identity,
      client: fixture.client,
      tokenProvider: () {
        started.complete();
        return token.future;
      },
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      repository: repo,
      storage: storage,
      pendingLegacyWrite: () async => pending,
    );
    final inspection = session.inspect();
    await started.future;
    var drained = false;
    final closing = session.revokeAndDrain().then((_) => drained = true);
    await Future<void>.delayed(Duration.zero);
    expect(drained, isFalse);
    token.complete('synthetic-revision-token');
    expect((await inspection).status, RevisionMigrationStatus.blocked);
    await closing;
    expect(drained, isTrue);
    expect(fixture.requests, 0);
    expect((await session.inspect()).status, RevisionMigrationStatus.blocked);
  });
  test('renewable bearer preflight succeeds for pinned account', () async {
    var renewals = 0;
    final session = RevisionAccountSyncPreview(
      identity: identity,
      client: fixture.client,
      tokenProvider: () async {
        renewals++;
        return 'synthetic-revision-token';
      },
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      repository: repo,
      storage: storage,
      pendingLegacyWrite: () async => pending,
    );
    final review = await session.inspect();
    expect(review.status, RevisionMigrationStatus.readyForReview);
    expect(await session.publish(review), MigrationPublicationStatus.complete);
    expect(renewals, 1);
    await session.revokeAndDrain();
  });
  test(
    'same pinned account preflight, atomic cutover, publish and revoke',
    () async {
      final session = open();
      expect(
        await session.attach(writer: 'fixture', mayImport: () => true),
        isNull,
      );
      final legacy = fixture.files[legacyName];
      final review = await session.inspect();
      expect(review.status, RevisionMigrationStatus.readyForReview);
      expect(
        await session.publish(review),
        MigrationPublicationStatus.complete,
      );
      final base = jsonDecode((await storage.readBase(scope))!);
      expect(base['base'], review.root!.id);
      final replica = (await session.attach(
        writer: 'fixture',
        mayImport: () => true,
      ))!;
      expect((await replica.run()).status, RevisionReplicaStatus.current);
      expect(
        (await session.inspectCheckpoint()).status,
        RevisionCheckpointStatus.ready,
      );
      await repo.addSubject('Synthetic B');
      expect(
        (await session.inspectCheckpoint()).status,
        RevisionCheckpointStatus.unsettled,
      );
      expect((await replica.run()).status, RevisionReplicaStatus.published);
      expect((await replica.run()).status, RevisionReplicaStatus.current);
      expect(fixture.files[legacyName], legacy);
      expect(fixture.attempts.length, 3);
      expect(fixture.attempts.values, everyElement(1));
      expect(fixture.attempts.containsKey(legacyName), isFalse);
      session.revoke();
      final count = fixture.requests;
      expect((await replica.run()).status, RevisionReplicaStatus.blocked);
      expect(fixture.requests, count);
    },
  );
  test('UI session requires explicit review and confirmation; auto sync remains off', () async {
    final center = RevisionSyncSessionController(
      session: open(),
      writer: 'fixture',
    );
    try {
      expect(fixture.requests, 0);
      await center.confirmMigration();
      expect(fixture.requests, 0);
      await center.inspectMigration();
      expect(
        center.migrationReview?.status,
        RevisionMigrationStatus.readyForReview,
      );
      expect(fixture.attempts, isEmpty);
      await center.confirmMigration();
      expect(center.attached, isFalse);
      expect(fixture.attempts, isEmpty);
      const password = 'synthetic backup password';
      final backup = await SchoolBackupService(repo).export(password);
      await center.verifyMigrationBackup(backup, 'incorrect password');
      expect(center.migrationBackupVerified, isFalse);
      expect(fixture.attempts, isEmpty);
      await center.verifyMigrationBackup(backup, password);
      expect(center.migrationBackupVerified, isTrue);
      await center.inspectMigration();
      expect(center.migrationBackupVerified, isFalse);
      await center.verifyMigrationBackup(backup, password);
      expect(center.canConfirmMigration, isTrue);
      await center.confirmMigration();
      expect(center.attached, isTrue);
      expect(center.enabled, isFalse);
      expect(fixture.attempts.length, 2);
      await center.inspectCheckpoint();
      expect(center.checkpoint?.status, RevisionCheckpointStatus.ready);
      final reviewed = center.checkpoint!.checkpoint!;
      await center.confirmArchive('wrong');
      expect(fixture.attempts.length, 2);
      await center.confirmArchive(reviewed.id);
      expect(center.archive, RevisionArchiveStatus.complete);
      expect(center.enabled, isFalse);
      center.revoke();
      expect(center.active, isFalse);
    } finally {
      center.dispose();
    }
  });
  test('fresh second device adopts only exact existing history and receives without upload', () async {
    final source = open();
    expect(
      await source.publish(await source.inspect()),
      MigrationPublicationStatus.complete,
    );
    final first = (await source.attach(
      writer: 'fixture-first',
      mayImport: () => true,
    ))!;
    await repo.addSubject('Synthetic new revision');
    expect((await first.run()).status, RevisionReplicaStatus.published);
    final existing = Map<String, String>.of(fixture.files);
    final attempts = Map<String, int>.of(fixture.attempts);
    final otherRepo = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: '${dir.path}/second',
      factory: ffi.databaseFactoryFfi,
    );
    final otherStorage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/second/skolary_revision_v1_$scope.sqlite',
    );
    final second = RevisionAccountSyncPreview(
      identity: identity,
      client: fixture.client,
      token: 'synthetic-revision-token',
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      repository: otherRepo,
      storage: otherStorage,
      pendingLegacyWrite: () async => pending,
    );
    try {
      final review = await second.inspectExisting();
      expect(review.status, RevisionJoinStatus.readyEmpty);
      expect(review.requiresBackup, isFalse);
      expect(review.base, isNull);
      expect(
        await second.adoptExisting(review),
        MigrationPublicationStatus.complete,
      );
      expect(await otherRepo.subjects(), isEmpty);
      expect(fixture.files, existing);
      expect(fixture.attempts, attempts);
      final received = (await second.attach(
        writer: 'fixture-second',
        mayImport: () => true,
      ))!;
      expect((await received.run()).status, RevisionReplicaStatus.received);
      expect((await otherRepo.subjects()).length, 2);
      expect(fixture.attempts, attempts);
      expect((await received.run()).status, RevisionReplicaStatus.current);
      expect(
        await second.inspectExisting(),
        isA<RevisionJoinReview>().having(
          (v) => v.status,
          'status',
          RevisionJoinStatus.blocked,
        ),
      );
    } finally {
      second.revoke();
      await otherStorage.close();
      await otherRepo.close();
    }
  });

  test('second device requires a verified nonempty backup and rejects stale review', () async {
    final source = open();
    expect(
      await source.publish(await source.inspect()),
      MigrationPublicationStatus.complete,
    );
    final first = (await source.attach(
      writer: 'fixture-first',
      mayImport: () => true,
    ))!;
    final original = await repo.exportSyncTables();
    final otherRepo = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: '${dir.path}/second',
      factory: ffi.databaseFactoryFfi,
    );
    final otherStorage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/second/skolary_revision_v1_$scope.sqlite',
    );
    final second = RevisionAccountSyncPreview(
      identity: identity,
      client: fixture.client,
      token: 'synthetic-revision-token',
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      repository: otherRepo,
      storage: otherStorage,
      pendingLegacyWrite: () async => pending,
    );
    final center = RevisionSyncSessionController(
      session: second,
      writer: 'fixture-second',
    );
    try {
      await otherRepo.importSyncTables(
        original,
        expectedLocalFingerprint: JStudiosV080Snapshot(
          tables: await otherRepo.exportSyncTables(),
        ).fingerprint,
      );
      final stale = await second.inspectExisting();
      expect(stale.status, RevisionJoinStatus.readyCurrent);
      await repo.addSubject('Remote edit');
      expect((await first.run()).status, RevisionReplicaStatus.published);
      final attempts = Map<String, int>.of(fixture.attempts);
      expect(
        await second.adoptExisting(stale),
        MigrationPublicationStatus.reviewRequired,
      );
      expect(await otherStorage.readBase(scope), isNull);
      await center.inspectJoin();
      expect(center.joinReview?.status, RevisionJoinStatus.readyLegacy);
      expect(center.canConfirmJoin, isFalse);
      await center.confirmJoin();
      expect(center.attached, isFalse);
      final backup = await SchoolBackupService(otherRepo)
          .export('synthetic join password');
      await center.verifyJoinBackup(backup, 'synthetic join password');
      expect(center.canConfirmJoin, isTrue);
      await center.confirmJoin();
      expect(center.attached, isTrue);
      expect(center.enabled, isFalse);
      expect((await otherRepo.subjects()).length, 1);
      expect(fixture.attempts, attempts);
    } finally {
      center.dispose();
      second.revoke();
      await otherStorage.close();
      await otherRepo.close();
    }
  });

  test('divergent local records and changed legacy block joining', () async {
    final source = open();
    expect(
      await source.publish(await source.inspect()),
      MigrationPublicationStatus.complete,
    );
    final otherRepo = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: '${dir.path}/second',
      factory: ffi.databaseFactoryFfi,
    );
    final otherStorage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/second/skolary_revision_v1_$scope.sqlite',
    );
    final second = RevisionAccountSyncPreview(
      identity: identity,
      client: fixture.client,
      token: 'synthetic-revision-token',
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      repository: otherRepo,
      storage: otherStorage,
      pendingLegacyWrite: () async => pending,
    );
    try {
      final attempts = Map<String, int>.of(fixture.attempts);
      await otherRepo.addSubject('Independent local data');
      expect(
        (await second.inspectExisting()).status,
        RevisionJoinStatus.diverged,
      );
      fixture.files[legacyName] = 'invalid changed legacy';
      expect(
        (await second.inspectExisting()).status,
        RevisionJoinStatus.blocked,
      );
      expect(await otherStorage.readBase(scope), isNull);
      expect(fixture.attempts, attempts);
      expect(
        (await otherRepo.subjects()).single.name,
        'Independent local data',
      );
    } finally {
      second.revoke();
      await otherStorage.close();
      await otherRepo.close();
    }
  });

  test('foreign Graph user and changed scope prevent all mutation', () async {
    final session = open();
    final review = await session.inspect();
    expect(review.status, RevisionMigrationStatus.readyForReview);
    fixture.driveId = 'changed-drive';
    expect(
      await session.publish(review),
      isNot(MigrationPublicationStatus.complete),
    );
    expect(fixture.attempts, isEmpty);
  });
  test('owned workspace closes only after credential request drains', () async {
    final ownerDir = await Directory.systemTemp.createTemp('owner-lease-');
    final ownerRepo = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: ownerDir.path,
      factory: ffi.databaseFactoryFfi,
    );
    final ownerStore = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${ownerDir.path}/skolary_revision_v1_$scope.sqlite',
    );
    final token = Completer<String>();
    final started = Completer<void>();
    final owner = await RevisionOwnedSession.open(
      identity: identity,
      client: fixture.client,
      tokenProvider: () {
        started.complete();
        return token.future;
      },
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      pendingLegacyWrite: () async => false,
      writer: 'owner',
      openRepository: () async => ownerRepo,
      openStorage: (_, _) async => ownerStore,
    );
    try {
      expect(fixture.requests, 0);
      final work = owner.center.inspectMigration();
      await started.future;
      var closed = false;
      final close = owner.close().then((_) => closed = true);
      await Future<void>.delayed(Duration.zero);
      expect(owner.center.active, isFalse);
      expect(closed, isFalse);
      token.complete('synthetic-revision-token');
      await work;
      await close;
      expect(closed, isTrue);
      expect(fixture.requests, 0);
      await expectLater(ownerStore.readBase(scope), throwsA(anything));
      await owner.close();
    } finally {
      if (!token.isCompleted) token.complete('synthetic-revision-token');
      await owner.close();
      await ownerDir.delete(recursive: true);
    }
  });

  test('shared freeze witness blocks an independent replica after legacy restoration', () async {
    final session = open();
    expect(
      await session.publish(await session.inspect()),
      MigrationPublicationStatus.complete,
    );
    final first = (await session.attach(
      writer: 'fixture-a',
      mayImport: () => true,
    ))!;
    final secondDir = await Directory.systemTemp.createTemp(
      'cross-device-freeze-',
    );
    final secondRepo = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: secondDir.path,
      factory: ffi.databaseFactoryFfi,
    );
    final secondStore = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${secondDir.path}/skolary_revision_v1_$scope.sqlite',
    );
    final second = RevisionAccountSyncPreview(
      identity: identity,
      client: fixture.client,
      token: 'synthetic-revision-token',
      sessionActive: () => active,
      legacyQuiescent: () => paused,
      cutoverAuthorized: () => authorized,
      repository: secondRepo,
      storage: secondStore,
      pendingLegacyWrite: () async => false,
    );
    try {
      await secondRepo.importSyncTables(
        await repo.exportSyncTables(),
        expectedLocalFingerprint: JStudiosV080Snapshot(
          tables: await secondRepo.exportSyncTables(),
        ).fingerprint,
      );
      expect(
        await second.publish(await second.inspect()),
        MigrationPublicationStatus.complete,
      );
      final other = (await second.attach(
        writer: 'fixture-b',
        mayImport: () => true,
      ))!;
      final original = fixture.files[legacyName]!;
      await repo.addSubject('late legacy edit');
      await writeLegacy();
      expect((await first.run()).status, RevisionReplicaStatus.blocked);
      expect(fixture.attempts[fixture.freezeName], 1);
      expect(await session.isFrozen(), isTrue);
      fixture.files[legacyName] = original;
      await secondRepo.addSubject('Preserved independent edit');
      final attempts = Map<String, int>.of(fixture.attempts);
      expect((await other.run()).status, RevisionReplicaStatus.blocked);
      expect(await second.isFrozen(), isTrue);
      expect(fixture.attempts, attempts);
      expect((await secondRepo.subjects()).length, 2);
    } finally {
      await second.revokeAndDrain();
      await secondStore.close();
      await secondRepo.close();
      await secondDir.delete(recursive: true);
      await session.revokeAndDrain();
    }
  });

  test(
    'read-only checkpoint inspection never publishes a freeze witness',
    () async {
      final session = open();
      expect(
        await session.publish(await session.inspect()),
        MigrationPublicationStatus.complete,
      );
      await repo.addSubject('legacy drift');
      await writeLegacy();
      final attempts = Map<String, int>.of(fixture.attempts);
      expect(
        (await session.inspectCheckpoint()).status,
        RevisionCheckpointStatus.blocked,
      );
      expect(fixture.attempts, attempts);
      expect(await session.isFrozen(), isTrue);
    },
  );

  test('late legacy changes freeze attached replica without losing local edits', () async {
    final session = open();
    final review = await session.inspect();
    expect(await session.publish(review), MigrationPublicationStatus.complete);
    final replica = (await session.attach(
      writer: 'fixture',
      mayImport: () => true,
    ))!;
    await repo.addSubject('Synthetic local edit');
    final original = fixture.files[legacyName]!;
    await writeLegacy(); // simulate a late older device, never use actual Graph
    final count = fixture.attempts.length;
    expect((await replica.run()).status, RevisionReplicaStatus.blocked);
    expect(fixture.attempts.length, count + 1);
    expect(fixture.attempts[fixture.freezeName], 1);
    expect((await repo.subjects()).length, 2);
    expect(await session.isFrozen(), isTrue);
    expect(
      (await session.inspectLegacyDrift()).status,
      RevisionLegacyDriftStatus.localDiverged,
    );
    fixture.files[legacyName] = original;
    expect(
      (await session.inspectLegacyDrift()).status,
      RevisionLegacyDriftStatus.unchanged,
    );
    expect((await replica.run()).status, RevisionReplicaStatus.blocked);
    expect(
      (await session.inspectCheckpoint()).status,
      RevisionCheckpointStatus.blocked,
    );
    session.revoke();
    expect(
      await open().attach(writer: 'fixture', mayImport: () => true),
      isNull,
    );
  });
  test(
    'manifest tamper prevents future writes and restart attachment',
    () async {
      final session = open();
      final review = await session.inspect();
      expect(
        await session.publish(review),
        MigrationPublicationStatus.complete,
      );
      final replica = (await session.attach(
        writer: 'fixture',
        mayImport: () => true,
      ))!;
      final manifest = fixture.files.remove(fixture.manifestName)!;
      await repo.addSubject('Synthetic local edit');
      final count = fixture.attempts.length;
      expect((await replica.run()).status, RevisionReplicaStatus.blocked);
      expect(fixture.attempts.length, count + 1);
      expect(fixture.attempts[fixture.freezeName], 1);
      expect(await session.isFrozen(), isTrue);
      expect(
        (await session.inspectLegacyDrift()).status,
        RevisionLegacyDriftStatus.manifestChanged,
      );
      fixture.files[fixture.manifestName] = manifest;
      session.revoke();
      expect(
        await open().attach(writer: 'fixture', mayImport: () => true),
        isNull,
      );
    },
  );
}
