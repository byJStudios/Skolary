import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../backup/school_backup_service.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_probe_transport.dart';
import 'revision_replica_service.dart';
import 'synthetic_revision_genesis.dart';

/// Synthetic runtime only: real SQLite implementation, no real account data.
/// The caller supplies a dedicated MockClient with a genesis-mode fixture.
class RevisionGenesisProbeScenario {
  RevisionGenesisProbeScenario({
    required this.client,
    required this.factory,
    this.testRoot,
  });
  final http.Client client;
  final sqlite.DatabaseFactory factory;
  final String? testRoot;
  Future<String> run({
    required String nonce,
    required bool Function() active,
  }) async {
    final cloud = RevisionGenesisProbeTransport(
      nonce: nonce,
      client: client,
      token: 'synthetic-revision-token',
      active: active,
    );
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    const password = 'Synthetic-genesis-runtime-password';
    void require(bool value) {
      if (!value || !active()) {
        throw StateError('Genesis runtime verification failed.');
      }
    }

    try {
      repository = await JStudiosSchoolRepository.open(
        tenantId: cloud.tenantId,
        userId: cloud.user,
        factory: factory,
        rootDirectory: testRoot,
      );
      final repo = repository;
      final scope = repo.accountScope.substring(7, 71);
      final name = 'skolary_revision_v1_$scope.sqlite';
      final dbPath = testRoot == null ? '/$name' : path.join(testRoot!, name);
      Future<SqliteSyncStorage> open() => SqliteSyncStorage.openRevision(
        factory: factory,
        scope: scope,
        databasePath: dbPath,
      );
      storage = await open();
      require(
        await storage.readBase(scope) == null &&
            (await repo.subjects()).isEmpty,
      );
      await storage.recordCutoverIntent(scope);
      SyntheticRevisionGenesis publisher() => SyntheticRevisionGenesis(
        cloud: cloud,
        repository: repo,
        storage: storage!,
        authorized: active,
        legacyQuiescent: active,
        pendingLegacyWrite: () async => false,
        clock: () => DateTime.utc(2026, 1, 1),
      );
      await repo.addSubject('Synthetic genesis record');
      final p = publisher(), review = await p.inspect();
      require(review != null);
      final backup = await SchoolBackupService(repo).export(password);
      require(
        await p.publish(review!, backup: backup, password: password) ==
            GenesisStatus.complete,
      );
      await storage.close();
      storage = await open();
      final guard = await publisher().attach();
      require(guard != null);
      await repo.addSubject('Synthetic genesis follow-up');
      final replica = RevisionReplicaService(
        transport: guard!,
        repository: repo,
        storage: storage,
        writer: 'genesis-runtime',
        mayImport: active,
      );
      require((await replica.run()).status == RevisionReplicaStatus.published);
      require((await replica.run()).status == RevisionReplicaStatus.current);
      require((await guard.load()).ids.length == 2);
      require(await storage.readPendingWrite(scope) == null);
      return nonce;
    } finally {
      try {
        await storage?.close();
      } finally {
        await repository?.close();
      }
    }
  }
}
