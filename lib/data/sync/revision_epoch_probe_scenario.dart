import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../../domain/sync/revision_epoch_seal.dart';
import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/sync_revision.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_archive_publisher.dart';
import 'revision_epoch_publisher.dart';
import 'revision_probe_transport.dart';
import 'revision_replica_service.dart';

class RevisionEpochScenarioException implements Exception {
  const RevisionEpochScenarioException(this.phase);
  final String phase;
  @override
  String toString() => 'Epoch probe failed: $phase';
}

/// Shared native and web runtime fixture. All records and filenames are
/// synthetic. The scenario exercises archive, rotation, local SQL adoption,
/// re-open, late predecessor detection and a durable fence.
class RevisionEpochProbeScenario {
  RevisionEpochProbeScenario({
    required this.client,
    required this.factory,
    this.testRoot,
  });
  final http.Client client;
  final sqlite.DatabaseFactory factory;
  final String? testRoot;
  Future<String> run({
    required String nonce,
    required String token,
    required bool Function() active,
  }) async {
    final transport = RevisionProbeTransport(
      nonce: nonce,
      client: client,
      token: token,
      active: active,
    );
    final name = JStudiosSchoolRepository.scopedFileName(
      transport.tenantId,
      transport.user,
    );
    final scope = name.substring(7, 71);
    final filename = 'skolary_revision_v1_$scope.sqlite';
    final dbPath = testRoot == null
        ? '/$filename'
        : path.join(testRoot!, filename);
    Future<SqliteSyncStorage> openStore() => SqliteSyncStorage.openRevision(
      factory: factory,
      scope: scope,
      databasePath: dbPath,
    );
    Future<RevisionStartupStorage> inspectStore() =>
        SqliteSyncStorage.inspectRevisionLocation(
          factory: factory,
          scope: scope,
          databasePath: dbPath,
        );
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    var phase = 'fresh-epoch-store';
    void require(bool condition) {
      if (!condition || !active()) throw RevisionEpochScenarioException(phase);
    }

    try {
      require(await inspectStore() == RevisionStartupStorage.unselected);
      phase = 'fresh-epoch-cloud';
      require((await transport.load()).ids.isEmpty);
      phase = 'fresh-epoch-repository';
      repository = await JStudiosSchoolRepository.open(
        tenantId: transport.tenantId,
        userId: transport.user,
        factory: factory,
        rootDirectory: testRoot,
      );
      final repo = repository;
      phase = 'fresh-epoch-journal';
      storage = await openStore();
      require(
        (await repo.subjects()).isEmpty &&
            await storage.readBase(scope) == null,
      );
      phase = 'persist-cutover-marker';
      await storage.recordCutoverIntent(scope);
      await storage.close();
      storage = null;
      final startup = await inspectStore();
      phase = 'inspect-cutover-marker-${startup.name}';
      require(startup == RevisionStartupStorage.locked);
      phase = 'reopen-cutover-journal';
      storage = await openStore();
      Future<JStudiosV080Snapshot> snapshot() async =>
          JStudiosV080Snapshot(tables: await repo.exportSyncTables());
      JStudiosV080CloudDocument document(
        JStudiosV080Snapshot snap,
        String writer,
      ) => JStudiosV080CloudDocument(
        tenantId: transport.tenantId,
        userId: transport.user,
        snapshot: snap,
        writer: writer,
        writtenAt: DateTime.utc(2026, 1, 1),
      );
      phase = 'create-predecessor-root';
      await repo.addSubject('Epoch A');
      final initial = RevisionMigrationAnchor.prepare(
        tenant: transport.tenantId,
        user: transport.user,
        itemId: 'synthetic-legacy',
        etag: 'v1',
        legacyRaw: document(await snapshot(), 'epoch-legacy').toJson(),
      );
      await transport.create(initial.root);
      phase = 'create-predecessor-head';
      await repo.addSubject('Epoch B');
      final head = SyncRevision.create(
        document(await snapshot(), 'epoch-head'),
        [initial.root.id],
      );
      await transport.create(head);
      phase = 'persist-predecessor-base';
      await storage.replaceRevisionBase(
        scope,
        expected: null,
        bytes: utf8.encode(
          RevisionReplicaLineage(head.id, {head.id, initial.root.id}).encode(),
        ),
      );
      Future<RevisionCheckpointReview> inspect() async {
        final lineage = RevisionReplicaLineage.decode(
          await storage!.readBase(scope),
        );
        final graph = await transport.load(previouslySeen: lineage.seen);
        return RevisionCheckpointReview.inspect(
          anchor: initial.anchor,
          graph: graph,
          lineage: lineage,
          local: await snapshot(),
          hasPending: await storage!.readPendingWrite(scope) != null,
        );
      }

      RevisionEpochPublisher publisher() => RevisionEpochPublisher(
        predecessor: transport,
        archive: transport,
        cloud: transport,
        storage: storage!,
        inspect: inspect,
        authorized: active,
      );
      phase = 'archive-rotation';
      final checkpoint = (await inspect()).checkpoint!;
      require(
        await RevisionArchivePublisher(
              cloud: transport,
              guarded: transport,
              storage: storage,
              inspect: inspect,
              active: active,
            ).publish(checkpoint) ==
            RevisionArchiveStatus.complete,
      );
      var p = publisher();
      final seal = (await p.prepare(checkpoint))!;
      require(await p.publish(seal) == EpochPublicationStatus.complete);
      final old = await storage.readBase(scope);
      require(await p.adoptSettled(seal, repo) == EpochCarryStatus.unchanged);
      final receipt = jsonDecode(
        (await storage.readEpochAdoption(scope, seal.predecessor))!,
      ) as Map;
      require(receipt['oldBase'] == old);
      phase = 'epoch-reopen';
      await storage.close();
      storage = null;
      require(await inspectStore() == RevisionStartupStorage.locked);
      storage = await openStore();
      p = publisher();
      final fence = (await p.reopenAdopted(seal))!;
      final service = RevisionReplicaService(
        transport: fence,
        repository: repo,
        storage: storage,
        writer: 'epoch-probe',
        mayImport: active,
      );
      require((await service.run()).status == RevisionReplicaStatus.current);
      await repo.addSubject('Epoch C');
      require((await service.run()).status == RevisionReplicaStatus.published);
      require((await service.run()).status == RevisionReplicaStatus.current);
      final next = await fence.load();
      require(next.ids.length == 2);
      phase = 'late-predecessor';
      final late = SyncRevision.create(
        document(head.document.snapshot, 'late-old-device'),
        [head.id],
      );
      await transport.create(late);
      var blocked = false;
      try {
        await fence.load();
      } catch (_) {
        blocked = true;
      }
      require(blocked);
      require((await p.inspectPredecessor(seal)).lateIds.contains(late.id));
      require(
        await storage.readEpochFence(scope, seal.predecessor, 'blocked') !=
            null,
      );
      require(await storage.readPendingWrite(scope) == null);
      require((await repo.subjects()).length == 3);
      require((await transport.load()).ids.length == 3);
      require((await transport.loadSuccessor(seal)).ids.length == 2);
      phase = 'durable-fence';
      await storage.close();
      storage = null;
      require(await inspectStore() == RevisionStartupStorage.locked);
      phase = 'fresh-epoch-journal';
      storage = await openStore();
      require(
        await storage.readEpochFence(scope, seal.predecessor, 'blocked') !=
            null,
      );
      require(await storage.readEpochAdoption(scope, seal.predecessor) != null);
      return nonce;
    } catch (error) {
      if (error is RevisionEpochScenarioException) rethrow;
      throw RevisionEpochScenarioException(phase);
    } finally {
      try {
        await storage?.close();
      } finally {
        await repository?.close();
      }
    }
  }
}
