import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/data/sync/synthetic_revision_genesis.dart';
import 'package:schul_manager_2/domain/sync/revision_genesis_anchor.dart';
import 'package:schul_manager_2/domain/sync/revision_migration_anchor.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

import 'support/revision_probe_cloud.dart';

const nonce = 'a1234567890abcdef1234567890abcde';
const password = 'Synthetic-Genesis-Backup-Password';
const legacyName = 'school-records-v080-v1.json';

class Workspace {
  Workspace(this.dir, this.repo, this.store, this.transport);
  final Directory dir;
  final JStudiosSchoolRepository repo;
  SqliteSyncStorage store;
  final RevisionGenesisProbeTransport transport;
  bool active = true, authorized = true, quiescent = true, pending = false;
  String get scope => store.scope;
  SyntheticRevisionGenesis publisher({DateTime? time}) =>
      SyntheticRevisionGenesis(
        cloud: transport,
        repository: repo,
        storage: store,
        authorized: () => authorized,
        legacyQuiescent: () => quiescent,
        pendingLegacyWrite: () async => pending,
        clock: () => time ?? DateTime.utc(2026, 1, 1),
      );
  Future<Uint8List> backup() => SchoolBackupService(repo).export(password);
  Future<void> reopen() async {
    final s = scope;
    await store.close();
    store = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: s,
      databasePath: '${dir.path}/skolary_revision_v1_$s.sqlite',
    );
  }

  Future<void> close() async {
    await store.close();
    await repo.close();
    await dir.delete(recursive: true);
  }

  static Future<Workspace> open(RevisionProbeCloud cloud) async {
    final dir = await Directory.systemTemp.createTemp('skolary-genesis-');
    late Workspace w;
    final t = RevisionGenesisProbeTransport(
      nonce: nonce,
      client: cloud.client,
      token: 'synthetic-revision-token',
      active: () => w.active,
    );
    final repo = await JStudiosSchoolRepository.open(
      tenantId: t.tenantId,
      userId: t.user,
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    final s = repo.accountScope.substring(7, 71);
    final store = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: s,
      databasePath: '${dir.path}/skolary_revision_v1_$s.sqlite',
    );
    await store.recordCutoverIntent(s);
    w = Workspace(dir, repo, store, t);
    return w;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late RevisionProbeCloud cloud;
  late Workspace w;
  setUp(() async {
    cloud = RevisionProbeCloud(nonce, genesisMode: true);
    w = await Workspace.open(cloud);
  });
  tearDown(() async {
    await w.close();
    cloud.client.close();
  });

  test(
    'genesis cache reuses only exact freshly listed immutable metadata',
    () async {
      await w.repo.addSubject('Cache fixture');
      final p = w.publisher(), r = (await p.inspect())!;
      expect(
        await p.publish(r, backup: await w.backup(), password: password),
        GenesisStatus.complete,
      );
      final file = cloud.name(r.anchor.rootId);
      final first = await w.transport.load();
      final count = cloud.downloadsByFile[file]!;
      expect(
        (await w.transport.load(previouslySeen: first.ids)).ids,
        first.ids,
      );
      expect(cloud.downloadsByFile[file], count);
      cloud.changeMetadata = true;
      expect(
        (await w.transport.load(previouslySeen: first.ids)).ids,
        first.ids,
      );
      expect(cloud.downloadsByFile[file], count + 1);
      // Changed listing size is a hard failure, even with cached content.
      cloud.listingSizeAdjustment = 1;
      await expectLater(
        w.transport.load(previouslySeen: first.ids),
        throwsA(anything),
      );
      cloud.listingSizeAdjustment = 0;
      cloud.omitLast = true;
      await expectLater(
        w.transport.load(previouslySeen: first.ids),
        throwsA(anything),
      );
      cloud.omitLast = false;
      cloud.files.remove(file);
      await expectLater(
        w.transport.load(previouslySeen: first.ids),
        throwsA(anything),
      );
    },
  );

  test(
    'fresh device adopts without import, then synchronizes in both directions',
    () async {
      await w.repo.addSubject('Original');
      final p = w.publisher(), r = (await p.inspect())!;
      expect(
        await p.publish(r, backup: await w.backup(), password: password),
        GenesisStatus.complete,
      );
      final other = await Workspace.open(cloud);
      try {
        final j = other.publisher(), review = await j.inspectJoin();
        expect(review.status, GenesisJoinStatus.empty);
        final before = Map<String, int>.of(cloud.attempts);
        expect(
          await j.adopt(
            review,
            backup: await other.backup(),
            password: password,
          ),
          GenesisStatus.complete,
        );
        expect(await other.repo.subjects(), isEmpty);
        expect(cloud.attempts, before);
        await other.reopen();
        final f = (await other.publisher().attach())!;
        final replica = RevisionReplicaService(
          transport: f,
          repository: other.repo,
          storage: other.store,
          writer: 'join-fixture',
          mayImport: () => true,
        );
        expect((await replica.run()).status, RevisionReplicaStatus.received);
        expect((await other.repo.subjects()).single.name, 'Original');
        expect(cloud.attempts, before);
        await other.repo.addSubject('Second device');
        expect((await replica.run()).status, RevisionReplicaStatus.published);
        final original = RevisionReplicaService(
          transport: (await p.attach())!,
          repository: w.repo,
          storage: w.store,
          writer: 'original',
          mayImport: () => true,
        );
        expect((await original.run()).status, RevisionReplicaStatus.received);
        expect((await w.repo.subjects()).map((x) => x.name).toSet(), {
          'Original',
          'Second device',
        });
      } finally {
        await other.close();
      }
    },
  );

  test(
    'divergent local records and stale join review never overwrite or adopt',
    () async {
      await w.repo.addSubject('Original');
      final p = w.publisher(), r = (await p.inspect())!;
      expect(
        await p.publish(r, backup: await w.backup(), password: password),
        GenesisStatus.complete,
      );
      final other = await Workspace.open(cloud);
      try {
        final j = other.publisher(),
            review = await j.inspectJoin(),
            backup = await other.backup();
        expect(review.ready, isTrue);
        await other.repo.addSubject('Unrelated local data');
        expect((await j.inspectJoin()).status, GenesisJoinStatus.diverged);
        expect(
          await j.adopt(review, backup: backup, password: password),
          GenesisStatus.reviewRequired,
        );
        expect(await other.store.readMigrationJournal(other.scope), isNull);
        expect(await other.store.readBase(other.scope), isNull);
        expect(
          (await other.repo.subjects()).single.name,
          'Unrelated local data',
        );
        expect(cloud.files.length, 2);
      } finally {
        await other.close();
      }
    },
  );

  test(
    'join ticket binds exact head; later remote change invalidates it',
    () async {
      final p = w.publisher(), r = (await p.inspect())!;
      expect(
        await p.publish(r, backup: await w.backup(), password: password),
        GenesisStatus.complete,
      );
      final other = await Workspace.open(cloud);
      try {
        final j = other.publisher(),
            review = await j.inspectJoin(),
            backup = await other.backup();
        expect(review.status, GenesisJoinStatus.current);
        final f = (await p.attach())!;
        await w.repo.addSubject('New head');
        final replica = RevisionReplicaService(
          transport: f,
          repository: w.repo,
          storage: w.store,
          writer: 'fixture',
          mayImport: () => true,
        );
        expect((await replica.run()).status, RevisionReplicaStatus.published);
        expect(
          await j.adopt(review, backup: backup, password: password),
          GenesisStatus.reviewRequired,
        );
        expect(await other.store.readMigrationJournal(other.scope), isNull);
        final next = await j.inspectJoin();
        expect(next.status, GenesisJoinStatus.root);
        expect(
          await j.adopt(next, backup: backup, password: password),
          GenesisStatus.complete,
        );
        expect(await other.repo.subjects(), isEmpty);
        expect(await other.publisher().attach(), isNotNull);
      } finally {
        await other.close();
      }
    },
  );

  test(
    'genesis anchor reconstructs exact root, old format rejects it',
    () async {
      final snapshot = JStudiosV080Snapshot(
        tables: await w.repo.exportSyncTables(),
      );
      final p = RevisionGenesisAnchor.prepare(
        tenant: w.transport.tenantId,
        user: w.transport.user,
        drive: cloud.driveId,
        root: cloud.rootId,
        snapshot: snapshot,
        createdAt: DateTime.utc(2026, 1, 1),
      );
      expect(p.anchor.reconstruct(snapshot).raw, p.revision.raw);
      expect(
        RevisionGenesisAnchor.decode(
          p.anchor.encode(),
          tenant: w.transport.tenantId,
          user: w.transport.user,
        ).encode(),
        p.anchor.encode(),
      );
      expect(
        () => RevisionMigrationAnchor.decode(
          p.anchor.encode(),
          tenant: w.transport.tenantId,
          user: w.transport.user,
        ),
        throwsFormatException,
      );
      expect(
        () => RevisionGenesisAnchor.decode(
          p.anchor.encode(),
          tenant: 'wrong',
          user: w.transport.user,
        ),
        throwsFormatException,
      );
      expect(
        () => RevisionGenesisAnchor.decode(
          ' ${p.anchor.encode()}',
          tenant: w.transport.tenantId,
          user: w.transport.user,
        ),
        throwsFormatException,
      );
      await w.repo.addSubject('New fixture');
      final changed = JStudiosV080Snapshot(
        tables: await w.repo.exportSyncTables(),
      );
      expect(() => p.anchor.reconstruct(changed), throwsFormatException);
    },
  );

  test('empty account initializes manifest and root then publishes normal revision', () async {
    final p = w.publisher();
    final review = (await p.inspect())!;
    expect(await w.store.readMigrationJournal(w.scope), isNull);
    expect(
      await p.publish(review, backup: await w.backup(), password: password),
      GenesisStatus.complete,
    );
    expect(cloud.files.keys, {
      cloud.manifestName,
      cloud.name(review.anchor.rootId),
    });
    expect(cloud.attempts.values, everyElement(1));
    expect(cloud.files.containsKey(legacyName), isFalse);
    await w.reopen();
    final fence = (await w.publisher().attach())!;
    expect(fence.allowsSyntheticBootstrap, isFalse);
    await w.repo.addSubject('Synthetic A');
    final replica = RevisionReplicaService(
      transport: fence,
      repository: w.repo,
      storage: w.store,
      writer: 'fixture',
      mayImport: () => true,
    );
    expect((await replica.run()).status, RevisionReplicaStatus.published);
    final graph = await fence.load();
    expect(graph.ids.length, 2);
    expect(
      graph.review().snapshot!.tables['subjects']!.single['name'],
      'Synthetic A',
    );
    expect(cloud.attempts.values, everyElement(1));
    expect(cloud.files.containsKey(legacyName), isFalse);
  });

  test(
    'competing devices reserve one manifest only; loser never writes root',
    () async {
      final other = await Workspace.open(cloud);
      final entered = Completer<void>(), release = Completer<void>();
      try {
        await w.repo.addSubject('A');
        await other.repo.addSubject('B');
        final a = w.publisher(),
            b = other.publisher(time: DateTime.utc(2026, 1, 2));
        final ar = (await a.inspect())!, br = (await b.inspect())!;
        final ab = await w.backup(), bb = await other.backup();
        cloud.beforePut = () async {
          if (!entered.isCompleted && cloud.attempts[cloud.manifestName] == 1) {
            entered.complete();
            await release.future;
          }
        };
        final pending = a.publish(ar, backup: ab, password: password);
        await entered.future.timeout(const Duration(seconds: 20));
        try {
          expect(
            await b.publish(br, backup: bb, password: password),
            GenesisStatus.complete,
          );
        } finally {
          release.complete();
        }
        expect(await pending, GenesisStatus.competing);
        expect(cloud.files[cloud.manifestName], br.anchor.encode());
        expect(cloud.files.containsKey(cloud.name(ar.anchor.rootId)), isFalse);
        expect(cloud.files.containsKey(cloud.name(br.anchor.rootId)), isTrue);
        expect(await w.store.readBase(w.scope), isNull);
        expect(
          await a.resume(backup: ab, password: password),
          GenesisStatus.blocked,
        );
      } finally {
        if (!release.isCompleted) release.complete();
        await other.close();
      }
    },
  );

  test(
    'lost responses reconcile exact manifest and root without replay',
    () async {
      await w.repo.addSubject('A');
      cloud.loseCommitResponse = true;
      final p = w.publisher(), r = (await p.inspect())!;
      final result = await p.publish(
        r,
        backup: await w.backup(),
        password: password,
      );
      expect(result, GenesisStatus.complete);
      expect(cloud.attempts.length, 2);
      expect(cloud.attempts.values, everyElement(1));
      await w.reopen();
      expect(await w.publisher().attach(), isNotNull);
    },
  );

  for (final manifest in [true, false]) {
    test(
      'uncertain absent ${manifest ? 'manifest' : 'root'} cannot be replayed after reopen',
      () async {
        final p = w.publisher(),
            r = (await p.inspect())!,
            backup = await w.backup();
        final target = manifest
            ? cloud.manifestName
            : cloud.name(r.anchor.rootId);
        cloud.rejectCommitFor = target;
        final expected = manifest
            ? GenesisStatus.manifestUnconfirmed
            : GenesisStatus.rootUnconfirmed;
        expect(
          await p.publish(r, backup: backup, password: password),
          expected,
        );
        expect(cloud.attempts[target], 1);
        expect(await w.store.readBase(w.scope), isNull);
        cloud.rejectCommitFor = null;
        await w.reopen();
        expect(
          await w.publisher().resume(backup: backup, password: password),
          expected,
        );
        expect(cloud.attempts[target], 1);
        expect(cloud.files.containsKey(target), isFalse);
      },
    );
  }

  for (final lateAtRoot in [false, true]) {
    test(
      'late legacy data during ${lateAtRoot ? 'root' : 'manifest'} PUT freezes initialization',
      () async {
        final p = w.publisher(),
            r = (await p.inspect())!,
            backup = await w.backup();
        final target = lateAtRoot
            ? cloud.name(r.anchor.rootId)
            : cloud.manifestName;
        cloud.beforePut = () async {
          if (cloud.attempts[target] == 1) {
            cloud.files[legacyName] = 'legacy-preserve-me';
          }
        };
        expect(
          await p.publish(r, backup: backup, password: password),
          GenesisStatus.competing,
        );
        expect(cloud.files[legacyName], 'legacy-preserve-me');
        expect(cloud.files.containsKey(cloud.manifestName), isTrue);
        expect(
          cloud.files.containsKey(cloud.name(r.anchor.rootId)),
          lateAtRoot,
        );
        expect(await w.store.readBase(w.scope), isNull);
        cloud.files.remove(legacyName);
        await w.reopen();
        expect(
          await w.publisher().resume(backup: backup, password: password),
          GenesisStatus.blocked,
        );
        expect(await w.publisher().attach(), isNull);
      },
    );
  }

  test(
    'backup, pending work, authorization, scope and unknown children are gates',
    () async {
      final p = w.publisher();
      w.pending = true;
      expect(await p.inspect(), isNull);
      w.pending = false;
      w.authorized = false;
      expect(await p.inspect(), isNull);
      w.authorized = true;
      w.quiescent = false;
      expect(await p.inspect(), isNull);
      w.quiescent = true;
      cloud.files['foreign.json'] = '{}';
      expect(await p.inspect(), isNull);
      expect(cloud.downloads, 0);
      cloud.files.clear();
      final r = (await p.inspect())!, backup = await w.backup();
      expect(
        await p.publish(r, backup: backup, password: 'wrong-password'),
        GenesisStatus.reviewRequired,
      );
      await w.repo.addSubject('Newer edit');
      expect(
        await p.publish(r, backup: backup, password: password),
        GenesisStatus.reviewRequired,
      );
      expect(cloud.attempts, isEmpty);
      expect(await w.store.readMigrationJournal(w.scope), isNull);
    },
  );

  test('prior legacy attempt blocks genesis claim atomically', () async {
    final p = w.publisher(),
        r = (await p.inspect())!,
        backup = await w.backup();
    await w.store.claimInitialLegacyAttempt(
      w.scope,
      utf8.encode('synthetic legacy receipt'),
    );
    expect(
      await p.publish(r, backup: backup, password: password),
      GenesisStatus.reviewRequired,
    );
    expect(cloud.attempts, isEmpty);
    expect(await p.inspect(), isNull);
  });

  test('incomplete listing never authorizes empty root', () async {
    final p = w.publisher();
    cloud.files['foreign.json'] = '{}';
    cloud.omitLast = true;
    expect(await p.inspect(), isNull);
    expect(cloud.downloads, 0);
    expect(cloud.attempts, isEmpty);
  });

  test('confirmed drift freezes completed lineage and publishes witness only on write', () async {
    final p = w.publisher(), r = (await p.inspect())!;
    expect(
      await p.publish(r, backup: await w.backup(), password: password),
      GenesisStatus.complete,
    );
    final fence = (await p.attach())!;
    final root = (await fence.load())[r.anchor.rootId]!;
    final child = SyncRevision.create(root.document, [root.id]);
    cloud.files[legacyName] = 'late legacy';
    await expectLater(fence.create(child), throwsStateError);
    expect(await w.store.migrationFrozen(w.scope), isTrue);
    expect(cloud.files.containsKey(cloud.freezeName), isTrue);
    expect(cloud.files.containsKey(cloud.name(child.id)), isFalse);
    cloud.files.remove(legacyName);
    await w.reopen();
    expect(await w.publisher().attach(), isNull);
  });

  test(
    'read-only drift inspection never publishes a remote freeze witness',
    () async {
      final p = w.publisher(), r = (await p.inspect())!;
      expect(
        await p.publish(r, backup: await w.backup(), password: password),
        GenesisStatus.complete,
      );
      final fence = (await p.attach())!;
      cloud.files[legacyName] = 'late legacy';
      await expectLater(fence.load(), throwsStateError);
      expect(await w.store.migrationFrozen(w.scope), isTrue);
      expect(cloud.files.containsKey(cloud.freezeName), isFalse);
    },
  );
}
