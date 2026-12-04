import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'graph_client.dart';
import 'sync_service.dart';

class TenantSafeSyncProbeException implements Exception {
  const TenantSafeSyncProbeException(this.phase, [this.detail]);
  final String phase;
  final String? detail;
  @override
  String toString() =>
      'Synthetic Safe Sync: $phase${detail == null ? "" : ": $detail"}';
}

/// Actual Safe Sync implementation, but with fixed synthetic records and
/// a unique test filename/account. Never calls the real school database
/// or the production cloud sync filename.
class TenantSafeSyncProbe {
  TenantSafeSyncProbe({
    required this.client,
    required this.factory,
    this.testRoot,
  });
  final http.Client client;
  final sqlite.DatabaseFactory factory;
  final String? testRoot;

  Future<String> run({
    required String nonce,
    required Future<String> Function() tokenProvider,
  }) async {
    final name = JStudiosV080GraphAppRoot.probeFileName(nonce);
    final identity = JStudiosV080SyncService.tenantProbeIdentity(nonce);
    final graph = JStudiosV080GraphAppRoot.tenantProbe(
      nonce: nonce,
      client: client,
    );
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    JStudiosV080SyncService? sync;
    var phase = 'fresh-cloud-namespace';
    void require(bool condition) {
      if (!condition) throw TenantSafeSyncProbeException(phase);
    }

    void requireStatus(
      JStudiosV080SyncResult result,
      JStudiosV080SyncStatus status,
    ) {
      if (result.status != status) {
        throw TenantSafeSyncProbeException(phase, result.message);
      }
    }

    Future<JStudiosV080Snapshot> snapshot() async =>
        JStudiosV080Snapshot(tables: await repository!.exportSyncTables());

    JStudiosV080CloudDocument parse(JStudiosV080GraphFile file) =>
        JStudiosV080CloudDocument.parse(
          file.content,
          identity.tenantId,
          identity.id,
          JStudiosSchoolRepository.syncTables.toSet(),
        );

    Future<JStudiosV080Snapshot> remoteEdit(int id, String name) async {
      final token = await tokenProvider();
      final current = await graph.read(token);
      final previous = current.file!;
      final tables = <String, List<Map<String, Object?>>>{
        for (final entry in parse(previous).snapshot.tables.entries)
          entry.key: [
            for (final row in entry.value) Map<String, Object?>.from(row),
          ],
      };
      tables['subjects']!.singleWhere((r) => r['id'] == id)['name'] = name;
      final next = JStudiosV080Snapshot(tables: tables);
      final document = JStudiosV080CloudDocument(
        tenantId: identity.tenantId,
        userId: identity.id,
        snapshot: next,
        writer: 'synthetic-other-device',
        writtenAt: DateTime.now().toUtc(),
      );
      await graph.upload(
        token: token,
        rootId: current.rootId,
        previous: previous,
        json: document.toJson(),
      );
      final verified = (await graph.read(token)).file!;
      require(
        verified.id == previous.id &&
            verified.etag != previous.etag &&
            parse(verified).snapshot.fingerprint == next.fingerprint,
      );
      return next;
    }

    try {
      final token = await tokenProvider();
      require((await graph.read(token)).file == null);
      phase = 'fresh-local-namespace';
      repository = await JStudiosSchoolRepository.open(
        tenantId: identity.tenantId,
        userId: identity.id,
        factory: factory,
        rootDirectory: testRoot,
      );
      require((await repository.subjects()).isEmpty);
      final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
          .firstMatch(repository.accountScope)!
          .group(1)!;
      final filename = 'skolary_sync_probe_v1_$scope.sqlite';
      storage = await SqliteSyncStorage.open(
        factory: factory,
        scope: scope,
        databasePath: testRoot == null
            ? '/$filename'
            : path.join(testRoot!, filename),
      );
      require(await storage.readBase(scope) == null);
      final repo = repository;
      final store = storage;
      sync = JStudiosV080SyncService.tenantProbe(
        nonce: nonce,
        repositoryProvider: repo.share,
        storage: store,
        client: client,
        tokenProvider: tokenProvider,
      );
      require(await sync.lastConfirmedFingerprint() == null);

      phase = 'initial-upload';
      final a = await repo.addSubject('Synthetic A');
      final b = await repo.addSubject('Synthetic B');
      var result = await sync.run(perform: true);
      requireStatus(result, JStudiosV080SyncStatus.current);
      final first = await snapshot();
      require((await sync.lastConfirmedFingerprint()) == first.fingerprint);
      require(
        parse((await graph.read(await tokenProvider())).file!)
                .snapshot
                .fingerprint ==
            first.fingerprint,
      );

      phase = 'remote-only-edit';
      final changed = await remoteEdit(b, 'Cloud B');
      result = await sync.run(perform: true);
      requireStatus(result, JStudiosV080SyncStatus.current);
      require((await snapshot()).fingerprint == changed.fingerprint);
      final firstRecovery = jsonDecode(
        (await store.readBackup(scope, result.backupPath!))!,
      );
      require(firstRecovery['fingerprint'] == first.fingerprint);

      phase = 'independent-merge';
      await repo.updateSubject(a, name: 'Local A', category: 'regular');
      final beforeMerge = await snapshot();
      await remoteEdit(b, 'Cloud B second');
      result = await sync.run(perform: true);
      requireStatus(result, JStudiosV080SyncStatus.current);
      final merged = await snapshot();
      require(
        parse((await graph.read(await tokenProvider())).file!)
                .snapshot
                .fingerprint ==
            merged.fingerprint,
      );
      require(
        (await repo.subjects()).map((s) => s.name).toSet().containsAll([
          'Local A',
          'Cloud B second',
        ]),
      );
      final mergeRecovery = jsonDecode(
        (await store.readBackup(scope, result.backupPath!))!,
      );
      require(mergeRecovery['fingerprint'] == beforeMerge.fingerprint);

      phase = 'same-record-conflict';
      await repo.updateSubject(
        a,
        name: 'Local conflict A',
        category: 'regular',
      );
      final localConflict = await snapshot();
      final remoteConflict = await remoteEdit(a, 'Cloud conflict A');
      final before = (await graph.read(await tokenProvider())).file!;
      result = await sync.run(perform: true);
      requireStatus(result, JStudiosV080SyncStatus.conflict);
      final after = (await graph.read(await tokenProvider())).file!;
      require(
        after.id == before.id &&
            after.etag == before.etag &&
            parse(after).snapshot.fingerprint == remoteConflict.fingerprint &&
            (await snapshot()).fingerprint == localConflict.fingerprint &&
            await sync.lastConfirmedFingerprint() == merged.fingerprint,
      );

      return name;
    } catch (error) {
      if (error is TenantSafeSyncProbeException) rethrow;
      throw TenantSafeSyncProbeException(
        phase,
        JStudiosV080SyncService.safeErrorMessage(error),
      );
    } finally {
      sync?.dispose();
      graph.dispose();
      await storage?.close();
      await repository?.close();
    }
  }

  /// Creates exactly one new synthetic file, then discards the successful
  /// response locally. Reopening the journal proves that reconciliation does
  /// not depend on the original service instance or the upload response.
  Future<String> runRecovery({
    required String nonce,
    required Future<String> Function() tokenProvider,
  }) async {
    final name = JStudiosV080GraphAppRoot.probeFileName(nonce);
    final identity = JStudiosV080SyncService.tenantProbeIdentity(nonce);
    final fault = _SingleCommitResponseLoss(client);
    final graph = JStudiosV080GraphAppRoot.tenantProbe(
      nonce: nonce,
      client: fault,
    );
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    JStudiosV080SyncService? sync;
    var phase = 'recovery-fresh-cloud';
    void require(bool condition) {
      if (!condition) throw TenantSafeSyncProbeException(phase);
    }

    try {
      final token = await tokenProvider();
      require((await graph.read(token, forceFresh: true)).file == null);
      phase = 'recovery-fresh-local';
      final repo = await JStudiosSchoolRepository.open(
        tenantId: identity.tenantId,
        userId: identity.id,
        factory: factory,
        rootDirectory: testRoot,
      );
      repository = repo;
      require((await repo.subjects()).isEmpty);
      final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
          .firstMatch(repo.accountScope)!
          .group(1)!;
      final filename = 'skolary_sync_probe_v1_$scope.sqlite';
      Future<SqliteSyncStorage> openStore() => SqliteSyncStorage.open(
        factory: factory,
        scope: scope,
        databasePath: testRoot == null
            ? '/$filename'
            : path.join(testRoot!, filename),
      );
      storage = await openStore();
      require(
        await storage.readBase(scope) == null &&
            await storage.readPendingWrite(scope) == null,
      );
      JStudiosV080SyncService openService(SqliteSyncStorage store) =>
          JStudiosV080SyncService.tenantProbe(
            nonce: nonce,
            repositoryProvider: repo.share,
            storage: store,
            client: fault,
            tokenProvider: tokenProvider,
          );
      sync = openService(storage);
      require(await sync.lastConfirmedFingerprint() == null);

      phase = 'recovery-lost-response';
      await repo.addSubject('Synthetic recovery');
      final local = JStudiosV080Snapshot(tables: await repo.exportSyncTables());
      final lost = await sync.run(perform: true);
      require(
        fault.responseDiscarded &&
            fault.putAttempts == 1 &&
            lost.status != JStudiosV080SyncStatus.current &&
            await sync.lastConfirmedFingerprint() == null,
      );
      final raw = await storage.readPendingWrite(scope);
      require(raw != null);

      phase = 'recovery-reopen-journal';
      sync.dispose();
      sync = null;
      await storage.close();
      storage = null;
      storage = await openStore();
      require(await storage.readPendingWrite(scope) == raw);
      sync = openService(storage);
      final blocked = await sync.run(perform: true);
      require(
        blocked.status == JStudiosV080SyncStatus.conflict &&
            fault.putAttempts == 1 &&
            await storage.readPendingWrite(scope) == raw,
      );
      final remoteBefore = (await graph.read(
        await tokenProvider(),
        forceFresh: true,
      )).file;
      require(remoteBefore != null);

      phase = 'recovery-acknowledge';
      final review = await sync.reviewPendingWrite();
      require(review != null && review.canAcknowledge);
      final result = await sync.acknowledgePendingWrite(review!);
      require(
        result.status == JStudiosV080SyncStatus.current &&
            await storage.readPendingWrite(scope) == null &&
            await sync.lastConfirmedFingerprint() == local.fingerprint,
      );
      final remoteAfter = (await graph.read(
        await tokenProvider(),
        forceFresh: true,
      )).file;
      require(
        remoteAfter != null &&
            remoteAfter.id == remoteBefore!.id &&
            remoteAfter.etag == remoteBefore.etag &&
            remoteAfter.content == remoteBefore.content &&
            fault.putAttempts == 1 &&
            (await sync.run(perform: true)).status ==
                JStudiosV080SyncStatus.current &&
            fault.putAttempts == 1 &&
            JStudiosV080Snapshot(tables: await repo.exportSyncTables())
                    .fingerprint ==
                local.fingerprint,
      );
      return name;
    } catch (error) {
      if (error is TenantSafeSyncProbeException) rethrow;
      throw TenantSafeSyncProbeException(
        phase,
        JStudiosV080SyncService.safeErrorMessage(error),
      );
    } finally {
      sync?.dispose();
      graph.dispose();
      await storage?.close();
      await repository?.close();
    }
  }
}

/// Only one PUT may leave this fixture. A successful response is deliberately
/// discarded after the upstream server responds; this is fault injection,
/// not an actual HTTP 404 from Microsoft. The underlying client is borrowed.
class _SingleCommitResponseLoss extends http.BaseClient {
  _SingleCommitResponseLoss(this._inner);
  final http.Client _inner;
  int putAttempts = 0;
  bool responseDiscarded = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method != 'GET' &&
        request.method != 'POST' &&
        request.method != 'PUT') {
      throw http.ClientException('Unexpected fixture request.');
    }
    if (request.method != 'PUT') return _inner.send(request);
    if (++putAttempts != 1) {
      throw http.ClientException('Second fixture PUT refused.');
    }
    final response = await _inner.send(request);
    if (response.statusCode != 200 && response.statusCode != 201) {
      return response;
    }
    await response.stream.drain<void>();
    responseDiscarded = true;
    throw http.ClientException('Synthetic lost commit response.');
  }
}
