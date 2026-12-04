import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/sync_revision.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_probe_transport.dart';
import 'revision_replica_service.dart';

class RevisionScenarioException implements Exception {
  const RevisionScenarioException(this.phase);
  final String phase;
}

/// Real transport, entirely invented records. Six new immutable revisions
/// at most; no production file contents are requested, no existing writes.
class RevisionProbeScenario {
  RevisionProbeScenario({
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
    final fault = _LoseOneResponse(client);
    final unreliable = RevisionProbeTransport(
      nonce: nonce,
      client: fault,
      token: token,
      active: active,
    );
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    var phase = 'initial-namespace';
    void require(bool condition) {
      if (!condition || !active()) throw RevisionScenarioException(phase);
    }

    try {
      require((await transport.load()).ids.isEmpty);
      repository = await JStudiosSchoolRepository.open(
        tenantId: RevisionProbeTransport.tenant,
        userId: transport.user,
        factory: factory,
        rootDirectory: testRoot,
      );
      final repo = repository;
      final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
          .firstMatch(repo.accountScope)!
          .group(1)!;
      final filename = 'skolary_revision_v1_$scope.sqlite';
      final dbPath = testRoot == null
          ? '/$filename'
          : path.join(testRoot!, filename);
      Future<SqliteSyncStorage> openStore() => SqliteSyncStorage.openRevision(
        factory: factory,
        scope: scope,
        databasePath: dbPath,
      );
      storage = await openStore();
      require(
        await storage.readBase(scope) == null &&
            await storage.readPendingWrite(scope) == null,
      );
      require((await repo.subjects()).isEmpty);
      Future<JStudiosV080Snapshot> snapshot() async =>
          JStudiosV080Snapshot(tables: await repo.exportSyncTables());
      SyncRevision make(
        JStudiosV080Snapshot snap,
        List<String> parents,
        String writer,
      ) => SyncRevision.create(
        JStudiosV080CloudDocument(
          tenantId: RevisionProbeTransport.tenant,
          userId: transport.user,
          snapshot: snap,
          writer: writer,
          writtenAt: DateTime.utc(2026, 1, 1),
        ),
        parents,
      );
      JStudiosV080Snapshot rename(
        JStudiosV080Snapshot source,
        int id,
        String name,
      ) => JStudiosV080Snapshot(
        tables: {
          for (final entry in source.tables.entries)
            entry.key: [
              for (final row in entry.value)
                if (entry.key == 'subjects' && row['id'] == id)
                  {...row, 'name': name}
                else
                  {...row},
            ],
        },
      );
      RevisionReplicaService replica(RevisionProbeTransport t) =>
          RevisionReplicaService(
            transport: t,
            repository: repo,
            storage: storage!,
            writer: 'synthetic-browser',
            mayImport: active,
          );
      phase = 'root';
      final a = await repo.addSubject('Synthetic A');
      final b = await repo.addSubject('Synthetic B');
      require(
        (await replica(transport).initialize()).status ==
            RevisionReplicaStatus.published,
      );
      var graph = await transport.load();
      require(graph.ids.length == 1);
      final base = graph[graph.heads.single]!;
      require(
        (await snapshot()).fingerprint == base.document.snapshot.fingerprint,
      );

      phase = 'concurrent-branches';
      await repo.updateSubject(a, name: 'Local A', category: 'regular');
      final local = await snapshot();
      final right = make(rename(base.document.snapshot, b, 'Native B'), [
        base.id,
      ], 'synthetic-native');
      await repo.validateBackupTables(
        right.document.snapshot.tables,
        expectedLocalFingerprint: local.fingerprint,
      );
      final outcomes = await Future.wait([
        replica(unreliable).run(),
        transport
            .create(right)
            .then(
              (_) =>
                  const RevisionReplicaResult(RevisionReplicaStatus.published),
            ),
      ]);
      require(
        outcomes[0].status == RevisionReplicaStatus.pending &&
            outcomes[1].status == RevisionReplicaStatus.published,
      );
      final pending = (await storage.readPendingWrite(scope))!;
      final leftRaw = jsonDecode(pending)['revision'] as String;
      final leftId = SyncRevision.digest(leftRaw);
      require(fault.puts == 1);

      phase = 'reopen-journal-recovery';
      await storage.close();
      storage = await openStore();
      require(await storage.readPendingWrite(scope) == pending);
      require(
        (await replica(transport).initialize()).status ==
            RevisionReplicaStatus.pending,
      );
      require(
        (await replica(transport).run()).status ==
            RevisionReplicaStatus.published,
      );
      require(await storage.readPendingWrite(scope) == null && fault.puts == 1);
      graph = await transport.load(previouslySeen: {base.id, leftId, right.id});
      require(graph.ids.length == 3 && graph.heads.length == 2);
      require(
        graph[leftId]!.raw == leftRaw && graph[right.id]!.raw == right.raw,
      );
      require(jsonDecode((await storage.readBase(scope))!)['base'] == leftId);

      phase = 'deterministic-merge';
      final merge = graph.deterministicMerge();
      require(
        (await replica(transport).run()).status ==
            RevisionReplicaStatus.published,
      );
      final merged = await transport.load(
        previouslySeen: {...graph.ids, merge.id},
      );
      require(merged.ids.length == 4 && merged.heads.single == merge.id);
      require(
        (await replica(transport).run()).status ==
            RevisionReplicaStatus.received,
      );
      final result = await snapshot();
      require(result.fingerprint == merge.document.snapshot.fingerprint);
      require(
        (await repo.subjects()).map((s) => s.name).toSet().containsAll([
          'Local A',
          'Native B',
        ]),
      );
      require(jsonDecode((await storage.readBase(scope))!)['base'] == merge.id);
      require(
        (await replica(transport).run()).status ==
            RevisionReplicaStatus.current,
      );

      phase = 'conflicting-edits-preserved';
      final c = make(rename(result, a, 'Conflict C'), [
        merge.id,
      ], 'synthetic-native');
      final d = make(rename(result, a, 'Conflict D'), [
        merge.id,
      ], 'synthetic-browser');
      await Future.wait([transport.create(c), transport.create(d)]);
      final conflict = await transport.load(
        previouslySeen: {...merged.ids, c.id, d.id},
      );
      require(
        conflict.ids.length == 6 &&
            conflict.review().status == RevisionReviewStatus.conflict,
      );
      require(
        (await replica(transport).run()).status ==
            RevisionReplicaStatus.conflict,
      );
      require((await snapshot()).fingerprint == result.fingerprint);
      require(conflict[c.id]!.raw == c.raw && conflict[d.id]!.raw == d.raw);
      require(conflict[base.id]!.raw == base.raw);
      require(
        (jsonDecode((await storage.readBase(scope))!)['seen'] as List).length ==
            6,
      );
      return nonce;
    } catch (error) {
      if (error is RevisionScenarioException) rethrow;
      throw RevisionScenarioException(phase);
    } finally {
      try {
        await storage?.close();
      } finally {
        await repository?.close();
      }
    }
  }
}

class _LoseOneResponse extends http.BaseClient {
  _LoseOneResponse(this.inner);
  final http.Client inner;
  int puts = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await inner.send(request);
    if (request.method == 'PUT') {
      puts++;
      if (puts == 1 && {200, 201}.contains(response.statusCode)) {
        await response.stream.drain<void>();
        throw http.ClientException('Synthetic lost commit response.');
      }
    }
    return response;
  }
}
