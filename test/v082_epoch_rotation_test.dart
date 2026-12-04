import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/data/sync/revision_archive_publisher.dart';
import 'package:schul_manager_2/data/sync/revision_epoch_publisher.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/domain/sync/revision_epoch_seal.dart';
import 'package:schul_manager_2/domain/sync/revision_history_checkpoint.dart';
import 'package:schul_manager_2/domain/sync/revision_migration_anchor.dart';
import 'package:schul_manager_2/domain/sync/revision_replica_lineage.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

import 'support/revision_probe_cloud.dart';

const nonce = 'b1234567890abcdef1234567890abcde';
const token = 'synthetic-revision-token';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory dir;
  late RevisionProbeCloud fixture;
  late RevisionProbeTransport transport;
  late JStudiosSchoolRepository repo;
  late SqliteSyncStorage storage;
  late RevisionMigrationAnchor anchor;
  late SyncRevision root, head;
  late String scope;
  late bool active, authorized;

  Future<JStudiosV080Snapshot> local() async =>
      JStudiosV080Snapshot(tables: await repo.exportSyncTables());
  JStudiosV080CloudDocument document(
    JStudiosV080Snapshot snapshot,
    String writer,
  ) => JStudiosV080CloudDocument(
    tenantId: transport.tenantId,
    userId: transport.user,
    snapshot: snapshot,
    writer: writer,
    writtenAt: DateTime.utc(2026),
  );
  Future<RevisionCheckpointReview> inspect() async {
    final lineage = RevisionReplicaLineage.decode(
      await storage.readBase(scope),
    );
    final graph = await transport.load(previouslySeen: lineage.seen);
    return RevisionCheckpointReview.inspect(
      anchor: anchor,
      graph: graph,
      lineage: lineage,
      local: await local(),
      hasPending: await storage.readPendingWrite(scope) != null,
    );
  }

  RevisionEpochPublisher publisher() => RevisionEpochPublisher(
    predecessor: transport,
    archive: transport,
    cloud: transport,
    storage: storage,
    inspect: inspect,
    authorized: () => authorized,
  );
  Future<RevisionHistoryCheckpoint> archive() async {
    final cp = (await inspect()).checkpoint!;
    expect(
      await RevisionArchivePublisher(
        cloud: transport,
        guarded: transport,
        storage: storage,
        inspect: inspect,
        active: () => active,
      ).publish(cp),
      RevisionArchiveStatus.complete,
    );
    return cp;
  }

  Future<RevisionEpochSeal> prepared() async {
    final cp = await archive();
    return (await publisher().prepare(cp))!;
  }

  String sealName(RevisionEpochSeal seal) =>
      'skolary-epoch-probe-$nonce-seal-${seal.predecessor}.json';
  String successorName(RevisionEpochSeal seal, String id) =>
      'skolary-epoch-probe-$nonce-${seal.successorRoot}-revision-$id.json';

  Future<RevisionEpochSeal> nextSeal(RevisionEpochSeal first) async {
    final graph = await transport.loadSuccessor(first);
    final head = graph[graph.heads.single]!;
    final raw = jsonEncode({
      'format': 'skolary-history-checkpoint-v1',
      'tenant': transport.tenantId,
      'user': transport.user,
      'root': first.successorRoot,
      'head': head.id,
      'fingerprint': head.document.snapshot.fingerprint,
      'sizes': {
        for (final id in (graph.ids.toList()..sort()))
          id: graph[id]!.byteLength,
      },
    });
    final checkpoint = RevisionHistoryCheckpoint.decode(
      raw,
      tenant: transport.tenantId,
      user: transport.user,
      expectedId: SyncRevision.digest(raw),
    );
    return RevisionEpochSeal.prepare(checkpoint, graph);
  }

  setUp(() async {
    active = authorized = true;
    dir = await Directory.systemTemp.createTemp('epoch-fixture-');
    fixture = RevisionProbeCloud(nonce);
    transport = RevisionProbeTransport(
      nonce: nonce,
      client: fixture.client,
      token: token,
      active: () => active,
    );
    repo = await JStudiosSchoolRepository.open(
      tenantId: transport.tenantId,
      userId: transport.user,
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfi,
    );
    scope = repo.accountScope.substring(7, 71);
    storage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
    );
    await repo.addSubject('A');
    final initial = RevisionMigrationAnchor.prepare(
      tenant: transport.tenantId,
      user: transport.user,
      itemId: 'legacy-fixture',
      etag: 'v1',
      legacyRaw: document(await local(), 'legacy').toJson(),
    );
    anchor = initial.anchor;
    root = initial.root;
    await transport.create(root);
    await repo.addSubject('B');
    head = SyncRevision.create(document(await local(), 'head'), [root.id]);
    await transport.create(head);
    await storage.replaceRevisionBase(
      scope,
      expected: null,
      bytes: utf8.encode(
        RevisionReplicaLineage(head.id, {root.id, head.id}).encode(),
      ),
    );
  });
  tearDown(() async {
    await storage.close();
    await repo.close();
    fixture.client.close();
    await dir.delete(recursive: true);
  });

  test('successor cache retains exact revision tuple only, rechecks seal and invalidates on change', () async {
    final p = publisher(), seal = await prepared();
    expect(await p.publish(seal), EpochPublicationStatus.complete);
    final file = successorName(seal, seal.successorRoot);
    final first = await transport.loadSuccessor(seal);
    final count = fixture.downloadsByFile[file]!;
    final seals = fixture.downloadsByFile[sealName(seal)]!;
    expect(
      (await transport.loadSuccessor(seal, previouslySeen: first.ids)).ids,
      first.ids,
    );
    expect(fixture.downloadsByFile[file], count);
    expect(fixture.downloadsByFile[sealName(seal)], greaterThan(seals));
    fixture.changeMetadata = true;
    expect(
      (await transport.loadSuccessor(seal, previouslySeen: first.ids)).ids,
      first.ids,
    );
    expect(fixture.downloadsByFile[file], count + 1);
    final raw = fixture.files.remove(sealName(seal))!;
    await expectLater(
      transport.loadSuccessor(seal, previouslySeen: first.ids),
      throwsA(anything),
    );
    fixture.files[sealName(seal)] = raw;
    transport.clearCache();
    expect(
      (await transport.loadSuccessor(seal, previouslySeen: first.ids)).ids,
      first.ids,
    );
    expect(fixture.downloadsByFile[file], count + 2);
    fixture.files.remove(file);
    await expectLater(
      transport.loadSuccessor(seal, previouslySeen: first.ids),
      throwsA(anything),
    );
  });

  test('verified archive, deterministic successor, atomic adoption and new revision preserve old history', () async {
    final p = publisher();
    final seal = await prepared();
    final before = Map<String, String>.of(fixture.files);
    final oldLineage = await storage.readBase(scope);
    expect(
      RevisionEpochSeal.decode(
        seal.encode(),
        tenant: transport.tenantId,
        user: transport.user,
        predecessor: root.id,
      ).id,
      seal.id,
    );
    expect(
      RevisionEpochSeal.prepare(
        seal.checkpoint,
        await transport.load(),
      ).successorRoot,
      seal.successorRoot,
    );
    expect(await p.publish(seal), EpochPublicationStatus.complete);
    expect(fixture.attempts[sealName(seal)], 1);
    expect(fixture.attempts[successorName(seal, seal.successorRoot)], 1);
    expect(await p.publish(seal), EpochPublicationStatus.complete);
    expect(fixture.attempts.values, everyElement(1));
    expect(await storage.readBase(scope), oldLineage);
    final fence = EpochPredecessorFence(
      transport,
      transport,
      root.id,
      storage: storage,
    );
    await expectLater(fence.load(), throwsStateError);
    expect(await p.adoptSettled(seal, repo), EpochCarryStatus.unchanged);
    final receipt = jsonDecode(
      (await storage.readEpochAdoption(scope, root.id))!,
    );
    expect(receipt['oldBase'], oldLineage);
    expect(
      RevisionReplicaLineage.decode(await storage.readBase(scope)).base,
      seal.successorRoot,
    );
    final next = EpochSuccessorFence(publisher: p, seal: seal);
    final service = RevisionReplicaService(
      transport: next,
      repository: repo,
      storage: storage,
      writer: 'next',
      mayImport: () => true,
    );
    expect((await service.run()).status, RevisionReplicaStatus.current);
    await repo.addSubject('C');
    expect((await service.run()).status, RevisionReplicaStatus.published);
    expect((await service.run()).status, RevisionReplicaStatus.current);
    expect((await next.load()).ids.length, 2);
    expect((await transport.load()).ids, {root.id, head.id});
    for (final e in before.entries) {
      expect(fixture.files[e.key], e.value);
    }
  });

  test(
    'a later seal fences first successor across restart and seal disappearance',
    () async {
      final p = publisher(), first = await prepared();
      expect(await p.publish(first), EpochPublicationStatus.complete);
      expect(await p.adoptSettled(first, repo), EpochCarryStatus.unchanged);
      final guard = EpochSuccessorFence(publisher: p, seal: first);
      final second = await nextSeal(first);
      await transport.createEpochSeal(second);
      final attempts = Map.of(fixture.attempts);
      final localBefore = await storage.readBase(scope);
      await expectLater(guard.load(), throwsStateError);
      expect(
        await storage.readEpochFence(scope, first.successorRoot, 'observed'),
        'skolary-epoch-fence-v1:observed:${second.id}',
      );
      fixture.files.remove(sealName(second));
      await storage.close();
      storage = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
      );
      final reopened = EpochSuccessorFence(publisher: publisher(), seal: first);
      final write = SyncRevision.create(
        document(await local(), 'old-successor'),
        [first.successorRoot],
      );
      await expectLater(reopened.create(write), throwsStateError);
      expect(await storage.readBase(scope), localBefore);
      expect(fixture.attempts, attempts);
      expect(
        fixture.files.containsKey(successorName(first, write.id)),
        isFalse,
      );
    },
  );

  test('later seal during successor PUT retains bytes and blocks subsequent writes', () async {
    final p = publisher(), first = await prepared();
    expect(await p.publish(first), EpochPublicationStatus.complete);
    expect(await p.adoptSettled(first, repo), EpochCarryStatus.unchanged);
    final guard = EpochSuccessorFence(publisher: p, seal: first);
    final second = await nextSeal(first);
    await repo.addSubject('Late edit');
    final write = SyncRevision.create(
      document(await local(), 'racing-successor'),
      [first.successorRoot],
    );
    fixture.beforePut = () async {
      fixture.beforePut = null;
      fixture.files[sealName(second)] = second.encode();
    };
    await expectLater(guard.create(write), throwsStateError);
    expect(fixture.files[successorName(first, write.id)], write.raw);
    expect(
      await storage.readEpochFence(scope, first.successorRoot, 'observed'),
      'skolary-epoch-fence-v1:observed:${second.id}',
    );
    final attempts = Map.of(fixture.attempts);
    await expectLater(guard.create(write), throwsStateError);
    expect(fixture.attempts, attempts);
  });

  test(
    'archive corruption and stale checkpoint cannot authorize sealing',
    () async {
      final seal = await prepared();
      fixture.files.remove('${fixture.archivePrefix}revision-${root.id}.json');
      final attempts = Map<String, int>.of(fixture.attempts);
      expect(await publisher().publish(seal), EpochPublicationStatus.blocked);
      expect(fixture.attempts, attempts);
      expect(fixture.files.containsKey(sealName(seal)), isFalse);
    },
  );

  test(
    'lost seal and root responses verify by readback without repeated PUT',
    () async {
      final seal = await prepared();
      fixture.loseCommitResponse = true;
      expect(await publisher().publish(seal), EpochPublicationStatus.complete);
      fixture.loseCommitResponse = false;
      expect(await publisher().publish(seal), EpochPublicationStatus.complete);
      expect(fixture.attempts.values, everyElement(1));
    },
  );

  test(
    'missing seal after ambiguous request is never replayed after reopen',
    () async {
      final seal = await prepared();
      fixture.rejectCommit = true;
      expect(
        await publisher().publish(seal),
        EpochPublicationStatus.sealUnconfirmed,
      );
      final attempts = Map<String, int>.of(fixture.attempts);
      await storage.close();
      storage = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
      );
      fixture.rejectCommit = false;
      expect(
        await publisher().publish(seal),
        EpochPublicationStatus.sealUnconfirmed,
      );
      expect(fixture.attempts, attempts);
    },
  );

  test(
    'missing successor root after ambiguous request is never replayed',
    () async {
      final seal = await prepared();
      fixture.rejectFile = successorName(seal, seal.successorRoot);
      expect(
        await publisher().publish(seal),
        EpochPublicationStatus.rootUnconfirmed,
      );
      final attempts = Map<String, int>.of(fixture.attempts);
      await storage.close();
      storage = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
      );
      fixture.rejectFile = null;
      expect(
        await publisher().publish(seal),
        EpochPublicationStatus.rootUnconfirmed,
      );
      expect(fixture.attempts, attempts);
      expect(fixture.files[sealName(seal)], seal.encode());
    },
  );

  test('late predecessor write during seal is preserved; successor not initialized', () async {
    final seal = await prepared();
    final late = SyncRevision.create(
      document(await local(), 'late-old-device'),
      [head.id],
    );
    fixture.beforePut = () async {
      fixture.beforePut = null;
      await transport.create(late);
    };
    final p = publisher();
    expect(await p.publish(seal), EpochPublicationStatus.lateChanges);
    expect((await p.inspectPredecessor(seal)).lateIds, {late.id});
    expect(fixture.files[fixture.name(late.id)], late.raw);
    expect((await transport.loadSuccessor(seal)).ids, isEmpty);
    expect(await p.adoptSettled(seal, repo), EpochCarryStatus.blocked);
  });

  test('late predecessor arrival after root fences successor without deleting either branch', () async {
    final seal = await prepared();
    final p = publisher();
    expect(await p.publish(seal), EpochPublicationStatus.complete);
    final next = EpochSuccessorFence(publisher: p, seal: seal);
    final late = SyncRevision.create(document(await local(), 'old-inflight'), [
      head.id,
    ]);
    final newRevision = SyncRevision.create(
      document(await local(), 'new-inflight'),
      [seal.successorRoot],
    );
    fixture.beforePut = () async {
      fixture.beforePut = null;
      await transport.create(late);
    };
    await expectLater(next.create(newRevision), throwsStateError);
    expect(fixture.files[fixture.name(late.id)], late.raw);
    expect(fixture.files[successorName(seal, newRevision.id)], newRevision.raw);
    await expectLater(next.load(), throwsStateError);
    expect((await p.inspectPredecessor(seal)).lateIds, {late.id});
    expect(await p.publish(seal), EpochPublicationStatus.lateChanges);
  });

  test('offline old base requires explicit carry, pending intent blocks, no local overwrite', () async {
    final seal = await prepared();
    final p = publisher();
    expect(await p.publish(seal), EpochPublicationStatus.complete);
    final old = await transport.load();
    final next = await transport.loadSuccessor(seal);
    final tables = root.document.snapshot.tables.map(
      (k, v) =>
          MapEntry(k, [for (final row in v) Map<String, Object?>.of(row)]),
    );
    tables['subjects']!.first['name'] = 'Offline edit';
    final offline = JStudiosV080Snapshot(tables: tables);
    final result = EpochCarryReview.inspect(
      seal: seal,
      predecessor: old,
      successor: next,
      oldBase: root.id,
      seen: {root.id},
      local: offline,
      hasPending: false,
    );
    expect(result.status, EpochCarryStatus.mergeCandidate);
    expect(
      result.candidate!.tables['subjects']!.map((r) => r['name']),
      containsAll(['Offline edit', 'B']),
    );
    expect(result.ticket, hasLength(64));
    // Empty local storage must not masquerade as an intentional deletion.
    final empty = JStudiosV080Snapshot(
      tables: {
        for (final name in JStudiosSchoolRepository.syncTables)
          name: <Map<String, dynamic>>[],
      },
    );
    expect(
      EpochCarryReview.inspect(
        seal: seal,
        predecessor: old,
        successor: next,
        oldBase: root.id,
        seen: {root.id},
        local: empty,
        hasPending: false,
      ).status,
      EpochCarryStatus.conflict,
    );
    expect(
      EpochCarryReview.inspect(
        seal: seal,
        predecessor: old,
        successor: next,
        oldBase: root.id,
        seen: {root.id},
        local: offline,
        hasPending: true,
      ).status,
      EpochCarryStatus.pending,
    );
    await repo.addSubject('Unsynced C');
    final previous = await storage.readBase(scope);
    expect(await p.adoptSettled(seal, repo), EpochCarryStatus.mergeCandidate);
    expect(await storage.readBase(scope), previous);
    expect((await repo.subjects()).length, 3);
  });

  test('fixed seal slot arbitrates competing checkpoints', () async {
    final first = await prepared();
    final previous = await storage.readBase(scope);
    await repo.addSubject('C');
    final latest = SyncRevision.create(document(await local(), 'latest'), [
      head.id,
    ]);
    await transport.create(latest);
    await storage.replaceRevisionBase(
      scope,
      expected: previous,
      bytes: utf8.encode(
        RevisionReplicaLineage(latest.id, {
          root.id,
          head.id,
          latest.id,
        }).encode(),
      ),
    );
    final second = await prepared();
    expect(second.id, isNot(first.id));
    await transport.createEpochSeal(
      first,
    ); // emulate an older in-flight contender
    expect(
      await publisher().publish(second),
      EpochPublicationStatus.competingSeal,
    );
    expect(fixture.files[sealName(first)], first.encode());
    expect(fixture.attempts[sealName(first)], 1);
  });

  test('durable successor fence remains blocked after late revision disappears and restart', () async {
    final seal = await prepared();
    final p = publisher();
    expect(await p.publish(seal), EpochPublicationStatus.complete);
    final late = SyncRevision.create(document(await local(), 'late'), [
      head.id,
    ]);
    await transport.create(late);
    await expectLater(
      EpochSuccessorFence(publisher: p, seal: seal).load(),
      throwsStateError,
    );
    fixture.files.remove(fixture.name(late.id)); // simulate remote history loss
    await storage.close();
    storage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
    );
    await expectLater(
      EpochSuccessorFence(publisher: publisher(), seal: seal).load(),
      throwsStateError,
    );
    expect(await publisher().publish(seal), EpochPublicationStatus.blocked);
    fixture.files.remove(sealName(seal)); // predecessor must not resume either
    await expectLater(
      EpochPredecessorFence(
        transport,
        transport,
        root.id,
        storage: storage,
      ).load(),
      throwsStateError,
    );
  });

  test(
    'late review merges disjoint changes without authorizing unfreeze',
    () async {
      final seal = await prepared();
      final p = publisher();
      expect(await p.publish(seal), EpochPublicationStatus.complete);
      final table = head.document.snapshot.tables.map(
        (k, v) =>
            MapEntry(k, [for (final row in v) Map<String, Object?>.of(row)]),
      );
      table['subjects']![0]['name'] = 'Late A';
      final late = SyncRevision.create(
        document(JStudiosV080Snapshot(tables: table), 'late'),
        [head.id],
      );
      final nextTable = head.document.snapshot.tables.map(
        (k, v) =>
            MapEntry(k, [for (final row in v) Map<String, Object?>.of(row)]),
      );
      nextTable['subjects']![1]['name'] = 'Next B';
      final nextRevision = SyncRevision.create(
        document(JStudiosV080Snapshot(tables: nextTable), 'next'),
        [seal.successorRoot],
      );
      await EpochSuccessorFence(publisher: p, seal: seal).create(nextRevision);
      await transport.create(late);
      final old = await transport.load();
      final next = await transport.loadSuccessor(seal);
      final review = EpochLateReview.inspect(
        seal: seal,
        predecessor: old,
        successor: next,
      );
      expect(review.status, EpochLateStatus.mergeCandidate);
      expect(
        review.candidate!.tables['subjects']!.map((r) => r['name']),
        containsAll(['Late A', 'Next B']),
      );
      expect(review.ticket, hasLength(64));
      await expectLater(
        EpochSuccessorFence(publisher: p, seal: seal).load(),
        throwsStateError,
      );
    },
  );

  test(
    'explicit authorization and account-bound seal decoding fail closed',
    () async {
      final seal = await prepared();
      final attempts = Map<String, int>.of(fixture.attempts);
      authorized = false;
      expect(
        await publisher().publish(seal),
        EpochPublicationStatus.reviewRequired,
      );
      expect(fixture.attempts, attempts);
      expect(
        () => RevisionEpochSeal.decode(
          seal.encode(),
          tenant: transport.tenantId,
          user: 'foreign',
          predecessor: root.id,
        ),
        throwsFormatException,
      );
    },
  );
}
