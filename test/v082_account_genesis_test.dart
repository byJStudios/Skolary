import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/data/sync/revision_archive_publisher.dart';
import 'package:schul_manager_2/data/sync/revision_epoch_publisher.dart';
import 'package:schul_manager_2/domain/sync/revision_epoch_seal.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/revision_history_checkpoint.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/data/sync/revision_sync_session_controller.dart';
import 'package:schul_manager_2/data/sync/revision_startup_policy.dart';
import 'package:schul_manager_2/data/sync/synthetic_revision_genesis.dart';

import 'support/revision_probe_cloud.dart';

const identity = MicrosoftUser(
  tenantId: 'fixture-tenant',
  id: 'fixture-user',
  email: 'fixture@example.invalid',
  displayName: 'Fixture',
);
const password = 'Fixture-account-genesis-password';

class Device {
  Device(this.dir, this.repo, this.store, this.cloud);
  final Directory dir;
  final JStudiosSchoolRepository repo;
  final SqliteSyncStorage store;
  final RevisionProbeCloud cloud;
  bool active = true, quiescent = true, authorized = true, pending = false;
  int tokenRequests = 0;
  static Future<Device> open(
    RevisionProbeCloud cloud, {
    MicrosoftUser user = identity,
  }) async {
    final dir = await Directory.systemTemp.createTemp('account-genesis-');
    final repo = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    final scope = repo.accountScope.substring(7, 71);
    final store = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
    );
    await store.recordCutoverIntent(scope);
    return Device(dir, repo, store, cloud);
  }

  RevisionAccountSyncPreview session({
    bool initial = true,
    MicrosoftUser user = identity,
  }) => RevisionAccountSyncPreview(
    identity: user,
    client: cloud.client,
    tokenProvider: () async {
      tokenRequests++;
      return 'synthetic-revision-token';
    },
    sessionActive: () => active,
    legacyQuiescent: () => quiescent,
    cutoverAuthorized: () => authorized,
    repository: repo,
    storage: store,
    pendingLegacyWrite: () async => pending,
    allowInitialPublication: initial,
  );
  Future<Uint8List> backup() => SchoolBackupService(repo).export(password);
  Future<void> close() async {
    await store.close();
    await repo.close();
    await dir.delete(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late RevisionProbeCloud cloud;
  late Device device;
  setUp(() async {
    cloud = RevisionProbeCloud(
      'aabbccddeeff00112233445566778899',
      accountUser: identity.id,
      productionNamespace: true,
      genesisMode: true,
    );
    device = await Device.open(cloud);
  });
  tearDown(() async {
    await device.close();
    cloud.client.close();
  });
  if (!RevisionAccountSyncPreview.enabled) {
    test('release without preview flags refuses account construction', () {
      expect(device.session, throwsUnsupportedError);
      expect(cloud.requests, 0);
    });
    return;
  }
  if (!SyntheticRevisionGenesis.accountPreviewEnabled ||
      RevisionStartupPolicy.approvedScope !=
          JStudiosSchoolRepository.scopedFileName(
            identity.tenantId,
            identity.id,
          )) {
    test(
      'genesis preview needs its own compile flag and exact scope',
      () async {
        final s = device.session();
        try {
          expect(s.genesisAvailable, isFalse);
          expect(await s.inspectGenesis(), isNull);
          expect(await s.inspectGenesisJoin(), isNull);
          expect(
            await s.resumeGenesis(Uint8List(0), password),
            GenesisStatus.blocked,
          );
          expect(cloud.requests, 0);
        } finally {
          await s.revokeAndDrain();
        }
      },
    );
    return;
  }

  test(
    'actual account controller initializes and connects join-only device',
    () async {
      await device.repo.addSubject('Initial fixture');
      final s = device.session();
      final center = RevisionSyncSessionController(
        session: s,
        writer: 'fixture-A',
      );
      try {
        expect(s.genesisAvailable, isTrue);
        await center.inspectGenesis(join: false);
        final initial = center.genesisReview!;
        expect(cloud.attempts, isEmpty);
        final backup = await device.backup();
        await center.confirmGenesis(backup, 'incorrect', initial: initial);
        expect(center.attached, isFalse);
        expect(cloud.attempts, isEmpty);
        await center.inspectGenesis(join: false);
        await center.confirmGenesis(
          backup,
          password,
          initial: center.genesisReview!,
        );
        expect(center.genesisResult, GenesisStatus.complete);
        expect(center.attached, isTrue);
        expect(center.genesisAttached, isTrue);
        expect(center.enabled, isFalse);
        expect(cloud.files.length, 2);
        expect(cloud.attempts.values, everyElement(1));
        final other = await Device.open(cloud);
        final joined = other.session(initial: false);
        try {
          expect(await joined.inspectGenesis(), isNull);
          expect(
            await joined.resumeGenesis(Uint8List(0), password),
            GenesisStatus.blocked,
          );
          final review = (await joined.inspectGenesisJoin())!;
          expect(review.status, GenesisJoinStatus.empty);
          final previous = Map<String, int>.of(cloud.attempts);
          expect(
            await joined.adoptGenesis(review, await other.backup(), password),
            GenesisStatus.complete,
          );
          expect(await other.repo.subjects(), isEmpty);
          expect(cloud.attempts, previous);
          final replica = (await joined.attach(
            writer: 'fixture-B',
            mayImport: () => true,
          ))!;
          expect((await replica.run()).status, RevisionReplicaStatus.received);
          expect((await other.repo.subjects()).single.name, 'Initial fixture');
          await other.repo.addSubject('Second fixture');
          expect((await replica.run()).status, RevisionReplicaStatus.published);
          expect(cloud.files.length, 3);
        } finally {
          await joined.revokeAndDrain();
          await other.close();
        }
        expect(device.tokenRequests, greaterThan(0));
      } finally {
        center.dispose();
        await s.revokeAndDrain();
      }
    },
  );

  test(
    'identity and session revocation reject writes before dispatch',
    () async {
      final s = device.session();
      try {
        cloud.rootId = 'other-root';
        final review = (await s.inspectGenesis())!;
        cloud.rootId = 'changed-root';
        expect(
          await s.publishGenesis(review, await device.backup(), password),
          GenesisStatus.reviewRequired,
        );
        expect(cloud.attempts, isEmpty);
        device.authorized = false;
        expect(await s.inspectGenesis(), isNull);
      } finally {
        await s.revokeAndDrain();
      }
    },
  );

  test('foreign approved scope cannot construct a genesis preview', () async {
    const foreign = MicrosoftUser(
      tenantId: 'fixture-tenant',
      id: 'foreign-user',
      email: 'foreign@example.invalid',
      displayName: 'Foreign fixture',
    );
    final other = await Device.open(cloud, user: foreign);
    final s = other.session(user: foreign);
    try {
      expect(s.genesisAvailable, isFalse);
      expect(await s.inspectGenesis(), isNull);
      expect(cloud.requests, 0);
    } finally {
      await s.revokeAndDrain();
      await other.close();
    }
  });

  test('genesis archive copies exact history without blocking ordinary synchronization', () async {
    await device.repo.addSubject('Initial fixture');
    final s = device.session();
    try {
      final r = (await s.inspectGenesis())!;
      expect(
        await s.publishGenesis(r, await device.backup(), password),
        GenesisStatus.complete,
      );
      final replica = (await s.attach(
        writer: 'fixture',
        mayImport: () => true,
      ))!;
      await device.repo.addSubject('Next fixture');
      expect((await replica.run()).status, RevisionReplicaStatus.published);
      expect((await replica.run()).status, RevisionReplicaStatus.current);
      final review = await s.inspectCheckpoint();
      expect(review.status, RevisionCheckpointStatus.ready);
      final checkpoint = review.checkpoint!;
      final original = Map<String, String>.of(cloud.files);
      final index = '${cloud.archivePrefix}index-${checkpoint.id}.json';
      cloud.loseCommitResponse = true;
      expect(
        await s.publishArchive(checkpoint),
        RevisionArchiveStatus.complete,
      );
      expect(cloud.files[index], checkpoint.encode());
      expect(cloud.attempts.keys.last, index);
      for (final entry in original.entries) {
        expect(cloud.files[entry.key], entry.value);
      }
      for (final id in checkpoint.sizes.keys) {
        expect(
          cloud.files['${cloud.archivePrefix}revision-$id.json'],
          original[cloud.name(id)],
        );
      }
      final attempts = Map<String, int>.of(cloud.attempts);
      expect(
        await s.publishArchive(checkpoint),
        RevisionArchiveStatus.complete,
      );
      expect(cloud.attempts, attempts);
      cloud.loseCommitResponse = false;
      await device.repo.addSubject('After archive');
      expect((await replica.run()).status, RevisionReplicaStatus.published);
      expect(await device.store.migrationFrozen(device.store.scope), isFalse);
      final fresh = await s.inspectCheckpoint();
      expect(fresh.checkpoint!.sizes.length, 3);
      final other = await Device.open(cloud);
      final joining = other.session(initial: false);
      try {
        expect(
          (await joining.inspectGenesisJoin())!.status,
          GenesisJoinStatus.empty,
        );
      } finally {
        await joining.revokeAndDrain();
        await other.close();
      }
    } finally {
      await s.revokeAndDrain();
    }
  });

  test(
    'orphaned archive cannot be mistaken for an empty cloud folder',
    () async {
      final s = device.session();
      try {
        cloud.files['${cloud.archivePrefix}revision-${'a' * 64}.json'] =
            'orphan';
        expect(await s.inspectGenesis(), isNull);
        expect(cloud.attempts, isEmpty);
        expect(cloud.downloads, 0);
      } finally {
        await s.revokeAndDrain();
      }
    },
  );

  if (RevisionEpochPublisher.accountPreviewEnabled) {
    for (final (multi, reject, conflict) in [
      (false, false, false),
      (false, true, false),
      (true, false, false),
      (true, true, false),
      (true, false, true),
    ]) {
      test(
        conflict
            ? 'two-hop offline carry rejects final-generation conflict'
            : '${multi ? 'two-hop' : 'one-hop'} offline carry preserves disjoint edits; ${reject ? 'missing' : 'lost'} upload response',
        () async {
          final s = device.session();
          final other = await Device.open(cloud);
          final j = other.session(initial: false);
          RevisionAccountSyncPreview? reopened;
          try {
            final one = await device.repo.addSubject('One');
            final two = await device.repo.addSubject('Two');
            expect(
              await s.publishGenesis(
                (await s.inspectGenesis())!,
                await device.backup(),
                password,
              ),
              GenesisStatus.complete,
            );
            final a = (await s.attach(
              writer: 'fixture-A',
              mayImport: () => true,
            ))!;
            expect(
              await j.adoptGenesis(
                (await j.inspectGenesisJoin())!,
                await other.backup(),
                password,
              ),
              GenesisStatus.complete,
            );
            final b = (await j.attach(
              writer: 'fixture-B',
              mayImport: () => true,
            ))!;
            expect((await b.run()).status, RevisionReplicaStatus.received);
            await device.repo.updateSubject(
              one,
              name: 'Cloud edit',
              category: 'regular',
            );
            expect((await a.run()).status, RevisionReplicaStatus.published);
            await other.repo.updateSubject(
              two,
              name: 'Offline edit',
              category: 'regular',
            );
            expect(
              await s.publishArchive((await s.inspectCheckpoint()).checkpoint!),
              RevisionArchiveStatus.complete,
            );
            final seal = (await s.inspectEpoch())!;
            expect(
              await s.confirmEpoch(seal, await device.backup(), password),
              EpochPublicationStatus.complete,
            );
            RevisionEpochSeal? secondSeal;
            if (multi) {
              await device.repo.addSubject('Middle generation edit');
              expect((await a.run()).status, RevisionReplicaStatus.published);
              expect(
                await s.publishArchive(
                  (await s.inspectCheckpoint()).checkpoint!,
                ),
                RevisionArchiveStatus.complete,
              );
              secondSeal = (await s.inspectEpoch())!;
              expect(
                await s.confirmEpoch(
                  secondSeal,
                  await device.backup(),
                  password,
                ),
                EpochPublicationStatus.complete,
              );
              expect((await b.run()).status, RevisionReplicaStatus.blocked);
            }
            if (conflict) {
              await device.repo.updateSubject(
                two,
                name: 'Conflicting tail edit',
                category: 'regular',
              );
              expect((await a.run()).status, RevisionReplicaStatus.published);
              final before = Map.of(cloud.files);
              final attempts = Map.of(cloud.attempts);
              final journal = await other.store.readEpochState(
                other.store.scope,
              );
              final local = JStudiosV080Snapshot(
                tables: await other.repo.exportSyncTables(),
              );
              final review = (await j.inspectEpochCarry(seal))!;
              expect(review.status, EpochCarryStatus.conflict);
              expect(review.ticket, isNull);
              expect(
                await j.confirmEpoch(seal, await other.backup(), password),
                EpochPublicationStatus.reviewRequired,
              );
              final after = await other.store.readEpochState(other.store.scope);
              expect(after.base, journal.base);
              expect(after.pending, isNull);
              expect(
                after.artifacts.keys.where((k) => k.startsWith('epoch_adopt_')),
                isEmpty,
              );
              expect(cloud.files, before);
              expect(cloud.attempts, attempts);
              expect(
                JStudiosV080Snapshot(
                  tables: await other.repo.exportSyncTables(),
                ).fingerprint,
                local.fingerprint,
              );
              return;
            }
            final review = (await j.inspectEpochCarry(seal))!;
            expect(review.status, EpochCarryStatus.mergeCandidate);
            final local = JStudiosV080Snapshot(
              tables: await other.repo.exportSyncTables(),
            );
            final backup = await other.backup();
            final before = Map<String, String>.of(cloud.files);
            final attempts = Map<String, int>.of(cloud.attempts);
            expect(
              await j.confirmEpoch(
                seal,
                backup,
                password,
                carryTicket: 'stale',
              ),
              EpochPublicationStatus.reviewRequired,
            );
            expect(cloud.attempts, attempts);
            expect(
              await other.store.readEpochAdoption(
                other.store.scope,
                seal.predecessor,
              ),
              isNull,
            );
            cloud.loseCommitResponse = !reject;
            cloud.rejectCommit = reject;
            expect(
              await j.confirmEpoch(
                seal,
                backup,
                password,
                carryTicket: review.ticket!,
              ),
              EpochPublicationStatus.carryPending,
            );
            expect(j.epochAdopted, isTrue);
            if (multi) {
              expect(j.epochAvailable, isFalse);
              expect(
                await other.store.readEpochAdoption(
                  other.store.scope,
                  secondSeal!.predecessor,
                ),
                isNotNull,
              );
              expect(
                cloud.attempts.keys
                    .toSet()
                    .difference(attempts.keys.toSet())
                    .single,
                contains(secondSeal.successorRoot),
              );
            }
            expect(
              JStudiosV080Snapshot(tables: await other.repo.exportSyncTables())
                  .fingerprint,
              local.fingerprint,
            );
            expect(
              await other.store.readPendingWrite(other.store.scope),
              isNotNull,
            );
            expect(cloud.attempts.length, attempts.length + 1);
            expect(cloud.attempts.values, everyElement(1));
            for (final e in before.entries) {
              expect(cloud.files[e.key], e.value);
            }
            final after = Map<String, int>.of(cloud.attempts);
            cloud.loseCommitResponse = false;
            cloud.rejectCommit = false;
            await j.revokeAndDrain();
            reopened = other.session(initial: false);
            var mayImport = false;
            var recovered = (await reopened.attach(
              writer: 'carry-reopen',
              mayImport: () => mayImport,
            ))!;
            expect(reopened.epochAdopted, isTrue);
            if (reject) {
              expect(
                (await recovered.run()).status,
                RevisionReplicaStatus.pending,
              );
              expect(
                (await recovered.run()).status,
                RevisionReplicaStatus.pending,
              );
              expect(
                JStudiosV080Snapshot(
                  tables: await other.repo.exportSyncTables(),
                ).fingerprint,
                local.fingerprint,
              );
              final review = await recovered.inspectPending();
              expect(review.status, RevisionPendingStatus.writeUnconfirmed);
              expect(review.retryTicket, isNotNull);
              expect(cloud.attempts, after);
              final retryTicket = review.retryTicket!;
              final revisionId = review.revisionId!;
              final originalPending = await other.store.readPendingWrite(
                other.store.scope,
              );
              expect(
                (await recovered.retryPending(
                  ticket: 'stale',
                  backup: backup,
                  password: password,
                )).status,
                RevisionReplicaStatus.blocked,
              );
              expect(
                (await recovered.retryPending(
                  ticket: retryTicket,
                  backup: backup,
                  password: 'wrong-password',
                )).status,
                RevisionReplicaStatus.blocked,
              );
              expect(cloud.attempts, after);
              expect(
                await other.store.readRevisionRetry(
                  other.store.scope,
                  revisionId,
                ),
                isNull,
              );
              // One case succeeds by exact immutable upload; the other
              // fails again and must stay pending without a third try.
              cloud.rejectCommit = !multi;
              final result = await recovered.retryPending(
                ticket: retryTicket,
                backup: backup,
                password: password,
              );
              expect(
                result.status,
                multi
                    ? RevisionReplicaStatus.pending
                    : RevisionReplicaStatus.blocked,
              );
              cloud.rejectCommit = false;
              final target = after.keys.singleWhere(
                (name) => name.contains(revisionId),
              );
              expect(cloud.attempts[target], after[target]! + 1);
              after[target] = after[target]! + 1;
              expect(cloud.attempts, after);
              expect(
                await other.store.readPendingWrite(other.store.scope),
                originalPending,
              );
              final marker = await other.store.readRevisionRetry(
                other.store.scope,
                revisionId,
              );
              expect(marker, isNotNull);
              expect((await recovered.inspectPending()).retryTicket, isNull);
              await reopened.revokeAndDrain();
              reopened = other.session(initial: false);
              recovered = (await reopened.attach(
                writer: 'retry-reopen',
                mayImport: () => mayImport,
              ))!;
              expect((await recovered.inspectPending()).retryTicket, isNull);
              expect(
                (await recovered.retryPending(
                  ticket: retryTicket,
                  backup: backup,
                  password: password,
                )).status,
                RevisionReplicaStatus.blocked,
              );
              expect(
                await other.store.readRevisionRetry(
                  other.store.scope,
                  revisionId,
                ),
                marker,
              );
              expect(
                (await recovered.run()).status,
                multi
                    ? RevisionReplicaStatus.paused
                    : RevisionReplicaStatus.pending,
              );
              if (multi) {
                mayImport = true;
                expect(
                  (await recovered.run()).status,
                  RevisionReplicaStatus.received,
                );
                expect(
                  (await other.repo.subjects()).map((x) => x.name).toSet(),
                  {'Cloud edit', 'Offline edit', 'Middle generation edit'},
                );
                expect(
                  await other.store.readPendingWrite(other.store.scope),
                  isNull,
                );
              } else {
                expect(
                  await other.store.readPendingWrite(other.store.scope),
                  originalPending,
                );
                expect(
                  JStudiosV080Snapshot(
                    tables: await other.repo.exportSyncTables(),
                  ).fingerprint,
                  local.fingerprint,
                );
              }
            } else {
              expect((await recovered.inspectPending()).retryTicket, isNull);
              expect(
                (await recovered.run()).status,
                RevisionReplicaStatus.paused,
              );
              mayImport = true;
              expect(
                (await recovered.run()).status,
                RevisionReplicaStatus.received,
              );
              expect((await other.repo.subjects()).map((x) => x.name).toSet(), {
                'Cloud edit',
                'Offline edit',
                if (multi) 'Middle generation edit',
              });
              expect((await a.run()).status, RevisionReplicaStatus.received);
              expect(
                (await device.repo.subjects()).map((x) => x.name).toSet(),
                {
                  'Cloud edit',
                  'Offline edit',
                  if (multi) 'Middle generation edit',
                },
              );
              expect(
                await other.store.readPendingWrite(other.store.scope),
                isNull,
              );
            }
            expect(cloud.attempts, after);
          } finally {
            await reopened?.revokeAndDrain();
            await j.revokeAndDrain();
            await s.revokeAndDrain();
            await other.close();
          }
        },
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }

    test(
      'new device joins sealed history without importing until sync enabled',
      () async {
        final s = device.session();
        final other = await Device.open(cloud);
        final j = other.session(initial: false);
        final center = RevisionSyncSessionController(
          session: j,
          writer: 'fixture-new',
        );
        RevisionAccountSyncPreview? reopened;
        try {
          await device.repo.addSubject('Before rotation');
          expect(
            await s.publishGenesis(
              (await s.inspectGenesis())!,
              await device.backup(),
              password,
            ),
            GenesisStatus.complete,
          );
          final a = (await s.attach(
            writer: 'fixture-A',
            mayImport: () => true,
          ))!;
          expect(
            await s.publishArchive((await s.inspectCheckpoint()).checkpoint!),
            RevisionArchiveStatus.complete,
          );
          final seal = (await s.inspectEpoch())!;
          expect(
            await s.confirmEpoch(seal, await device.backup(), password),
            EpochPublicationStatus.complete,
          );
          await device.repo.addSubject('After rotation');
          expect((await a.run()).status, RevisionReplicaStatus.published);
          final secondCp = (await s.inspectCheckpoint()).checkpoint!;
          expect(
            await s.publishArchive(secondCp),
            RevisionArchiveStatus.complete,
          );
          final secondSeal = (await s.inspectEpoch())!;
          expect(
            await s.confirmEpoch(secondSeal, await device.backup(), password),
            EpochPublicationStatus.complete,
          );
          final before = Map<String, int>.of(cloud.attempts);
          final review = (await j.inspectGenesisJoin())!;
          expect(review.status, GenesisJoinStatus.empty);
          expect(
            await j.adoptGenesis(review, await other.backup(), password),
            GenesisStatus.complete,
          );
          await center.attach();
          expect(center.attached, isTrue);
          expect(center.enabled, isFalse);
          await center.inspectEpoch();
          final observed = center.epochReview!;
          expect(center.canConfirmEpoch, isTrue);
          expect(center.epochCarry?.status, EpochCarryStatus.receiveReady);
          expect(
            (await j.inspectEpochCarry(observed))!.status,
            EpochCarryStatus.receiveReady,
          );
          final emptyBackup = await other.backup();
          await other.repo.addSubject('Do not overwrite');
          expect(
            (await j.inspectEpochCarry(observed))!.status,
            EpochCarryStatus.blocked,
          );
          expect(
            await j.confirmEpoch(observed, emptyBackup, password),
            isNot(EpochPublicationStatus.complete),
          );
          expect(
            await other.store.readEpochAdoption(
              other.store.scope,
              seal.predecessor,
            ),
            isNull,
          );
          expect((await other.repo.subjects()).single.name, 'Do not overwrite');
          // Explicit fixture-only cleanup, not part of the production join API.
          await other.repo.importSyncTables(
            JStudiosV080Snapshot(
              tables: {
                for (final name in JStudiosSchoolRepository.syncTables)
                  name: <Map<String, dynamic>>[],
              },
            ).tables,
            expectedLocalFingerprint: JStudiosV080Snapshot(
              tables: await other.repo.exportSyncTables(),
            ).fingerprint,
          );
          expect(
            (await j.inspectEpochCarry(observed))!.status,
            EpochCarryStatus.receiveReady,
          );
          await center.inspectEpoch();
          expect(center.canConfirmEpoch, isTrue);
          await center.confirmEpoch('stale-review-id', emptyBackup, password);
          expect(center.epochAdopted, isFalse);
          await center.confirmEpoch(
            center.epochReview!.id,
            emptyBackup,
            password,
          );
          expect(center.epochPublication, EpochPublicationStatus.complete);
          expect(center.epochAdopted, isTrue);
          expect(center.epochAvailable, isTrue);
          expect(center.enabled, isFalse);
          expect(await other.repo.subjects(), isEmpty);
          expect(cloud.attempts, before);
          // Intermediate receipt is durable and no intermediate data applied.
          expect(
            await other.store.readEpochAdoption(
              other.store.scope,
              seal.predecessor,
            ),
            isNotNull,
          );
          expect(
            await other.store.readEpochAdoption(
              other.store.scope,
              secondSeal.predecessor,
            ),
            isNull,
          );
          await j.revokeAndDrain();
          reopened = other.session(initial: false);
          final intermediate = (await reopened.attach(
            writer: 'fixture-intermediate',
            mayImport: () => true,
          ))!;
          expect(
            (await intermediate.run()).status,
            RevisionReplicaStatus.blocked,
          );
          expect(await other.repo.subjects(), isEmpty);
          final nextSeal = (await reopened.inspectEpoch())!;
          expect(nextSeal.id, secondSeal.id);
          expect(
            (await reopened.inspectEpochCarry(nextSeal))!.status,
            EpochCarryStatus.receiveReady,
          );
          expect(
            await reopened.confirmEpoch(nextSeal, emptyBackup, password),
            EpochPublicationStatus.complete,
          );
          expect(reopened.epochAvailable, isFalse);
          expect(
            await other.store.readEpochAdoption(
              other.store.scope,
              secondSeal.predecessor,
            ),
            isNotNull,
          );
          expect(await other.repo.subjects(), isEmpty);
          expect(cloud.attempts, before);
          await reopened.revokeAndDrain();
          reopened = other.session(initial: false);
          var mayImport = false;
          final b = (await reopened.attach(
            writer: 'fixture-new-reopen',
            mayImport: () => mayImport,
          ))!;
          expect(reopened.epochAdopted, isTrue);
          expect((await b.run()).status, RevisionReplicaStatus.paused);
          expect(await other.repo.subjects(), isEmpty);
          mayImport = true;
          expect((await b.run()).status, RevisionReplicaStatus.received);
          expect((await other.repo.subjects()).map((x) => x.name).toSet(), {
            'Before rotation',
            'After rotation',
          });
          expect(cloud.attempts, before);
          await other.repo.addSubject('New device record');
          expect((await b.run()).status, RevisionReplicaStatus.published);
          expect((await a.run()).status, RevisionReplicaStatus.received);
          expect((await device.repo.subjects()).length, 3);
        } finally {
          center.dispose();
          await reopened?.revokeAndDrain();
          await j.revokeAndDrain();
          await s.revokeAndDrain();
          await other.close();
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('account epoch archives, seals, adopts, reopens and fences an offline device', () async {
      await device.repo.addSubject('Initial fixture');
      final s = device.session();
      final other = await Device.open(cloud);
      final joining = other.session(initial: false);
      RevisionAccountSyncPreview? reopened;
      try {
        expect(
          await s.publishGenesis(
            (await s.inspectGenesis())!,
            await device.backup(),
            password,
          ),
          GenesisStatus.complete,
        );
        final replica = (await s.attach(
          writer: 'fixture-A',
          mayImport: () => true,
        ))!;
        expect(s.epochAvailable, isTrue);
        expect(await s.inspectEpoch(), isNull); // archive mandatory
        final join = (await joining.inspectGenesisJoin())!;
        expect(
          await joining.adoptGenesis(join, await other.backup(), password),
          GenesisStatus.complete,
        );
        final old = (await joining.attach(
          writer: 'fixture-B',
          mayImport: () => true,
        ))!;
        expect((await old.run()).status, RevisionReplicaStatus.received);
        expect((await replica.run()).status, RevisionReplicaStatus.current);
        final cp = (await s.inspectCheckpoint()).checkpoint!;
        expect(await s.publishArchive(cp), RevisionArchiveStatus.complete);
        final seal = (await s.inspectEpoch())!;
        final before = Map<String, String>.of(cloud.files);
        expect(
          await s.confirmEpoch(seal, await device.backup(), 'incorrect'),
          isNot(EpochPublicationStatus.complete),
        );
        expect(cloud.files, before);
        final oldBase = await device.store.readBase(device.store.scope);
        cloud.loseCommitResponse = true;
        expect(
          await s.confirmEpoch(seal, await device.backup(), password),
          EpochPublicationStatus.complete,
        );
        expect(s.epochAdopted, isTrue);
        expect(s.epochAvailable, isTrue);
        expect(await device.store.readBase(device.store.scope), isNot(oldBase));
        expect(cloud.attempts.values, everyElement(1));
        for (final e in before.entries) {
          expect(cloud.files[e.key], e.value);
        }
        cloud.loseCommitResponse = false;
        expect((await old.run()).status, RevisionReplicaStatus.blocked);
        final observed = (await joining.inspectEpoch())!;
        expect(observed.encode(), seal.encode());
        final sealName = 'skolary-epoch-v1-seal-${seal.predecessor}.json';
        final sealBytes = cloud.files.remove(sealName)!;
        final attemptsAfterSeal = Map<String, int>.of(cloud.attempts);
        expect(await joining.inspectEpoch(), isNull);
        expect((await old.run()).status, RevisionReplicaStatus.blocked);
        expect(cloud.attempts, attemptsAfterSeal);
        cloud.files[sealName] = sealBytes;
        expect(
          (await joining.inspectEpochCarry(observed))!.status,
          EpochCarryStatus.unchanged,
        );
        expect(
          await joining.confirmEpoch(observed, await other.backup(), password),
          EpochPublicationStatus.complete,
        );
        expect((await old.run()).status, RevisionReplicaStatus.current);
        await other.repo.addSubject('After transition');
        expect((await old.run()).status, RevisionReplicaStatus.published);
        expect((await replica.run()).status, RevisionReplicaStatus.received);
        expect((await device.repo.subjects()).length, 2);
        await s.revokeAndDrain();
        reopened = device.session();
        final again = (await reopened.attach(
          writer: 'fixture-A-reopen',
          mayImport: () => true,
        ))!;
        expect(reopened.epochAdopted, isTrue);
        expect((await again.run()).status, RevisionReplicaStatus.current);
        final secondCp = (await reopened.inspectCheckpoint()).checkpoint!;
        expect(secondCp.root, seal.successorRoot);
        expect(
          await reopened.publishArchive(secondCp),
          RevisionArchiveStatus.complete,
        );
        final secondSeal = (await reopened.inspectEpoch())!;
        expect(
          await reopened.confirmEpoch(
            secondSeal,
            await device.backup(),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        expect(reopened.epochAvailable, isFalse);
        expect((await old.run()).status, RevisionReplicaStatus.blocked);
        final secondObserved = (await joining.inspectEpoch())!;
        expect(secondObserved.id, secondSeal.id);
        expect(
          (await joining.inspectEpochCarry(secondObserved))!.status,
          EpochCarryStatus.unchanged,
        );
        expect(
          await joining.confirmEpoch(
            secondObserved,
            await other.backup(),
            password,
          ),
          EpochPublicationStatus.complete,
        );
        expect(joining.epochAvailable, isFalse);
        expect((await old.run()).status, RevisionReplicaStatus.current);
        expect((await again.run()).status, RevisionReplicaStatus.current);
        expect(cloud.attempts.values, everyElement(1));
        // Model a previously dispatched old-client write arriving after seal.
        final oldHead = SyncRevision.parse(
          before[cloud.name(cp.head)]!,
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
            writer: 'late-fixture',
            writtenAt: DateTime.utc(2026, 1, 1),
          ),
          [oldHead.id],
        );
        cloud.files[cloud.name(late.id)] = late.raw;
        final preserved = Map<String, String>.of(cloud.files);
        expect((await again.run()).status, RevisionReplicaStatus.blocked);
        expect(
          await device.store.readEpochFence(
            device.store.scope,
            seal.predecessor,
            'blocked',
          ),
          isNotNull,
        );
        expect(cloud.files, preserved);
        expect((await device.repo.subjects()).length, 2);
      } finally {
        await reopened?.revokeAndDrain();
        await s.revokeAndDrain();
        await joining.revokeAndDrain();
        await other.close();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  } else {
    test('account epoch writes are independently disabled', () async {
      final s = device.session();
      try {
        expect(
          await s.publishGenesis(
            (await s.inspectGenesis())!,
            await device.backup(),
            password,
          ),
          GenesisStatus.complete,
        );
        expect(
          await s.attach(writer: 'fixture', mayImport: () => true),
          isNotNull,
        );
        expect(s.epochAvailable, isFalse);
        expect(await s.inspectEpoch(), isNull);
        expect(cloud.files.length, 2);
      } finally {
        await s.revokeAndDrain();
      }
    });
  }

  test('legacy record blocks genesis but remains untouched', () async {
    final s = device.session();
    try {
      cloud.files['school-records-v080-v1.json'] = 'unmodified-fixture';
      expect(await s.inspectGenesis(), isNull);
      expect((await s.inspectGenesisJoin())!.ready, isFalse);
      expect(cloud.attempts, isEmpty);
      expect(cloud.files.values.single, 'unmodified-fixture');
      expect(cloud.downloads, 0);
    } finally {
      await s.revokeAndDrain();
    }
  });
}
