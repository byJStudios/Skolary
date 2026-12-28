import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/storage/sync_storage.dart';
import 'package:schul_manager_2/data/sync/sync_service.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';

const user = JStudiosV080SyncService.syntheticUser;
Future<JStudiosV080Snapshot> snapshot(JStudiosSchoolRepository repo) async =>
    JStudiosV080Snapshot(tables: await repo.exportSyncTables());

class FixtureCloud {
  String? content;
  int version = 0;
  int writes = 0;
  bool rejectNext = false;
  bool loseCommitResponse = false;
  bool applyBeforeLoss = false;
  int putAttempts = 0;
  String get etag => '"fixture-$version"';
  JStudiosV080CloudDocument get document => JStudiosV080CloudDocument.parse(
    content!,
    user.tenantId,
    user.id,
    JStudiosSchoolRepository.syncTables.toSet(),
  );
  void change(JStudiosV080Snapshot snapshot) {
    content = JStudiosV080CloudDocument(
      tenantId: user.tenantId,
      userId: user.id,
      writer: 'synthetic-cloud',
      writtenAt: DateTime.utc(2026, 1, 1),
      snapshot: snapshot,
    ).toJson();
    version++;
  }

  http.Response response(Object data, [int status = 200]) => http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  late final client = MockClient((req) async {
    expect(req.followRedirects, isFalse);
    if (req.url.host == 'graph.microsoft.com') {
      expect(req.headers['authorization'], 'Bearer synthetic-probe-token');
      expect(req.url.path, isNot(endsWith('/content')));
      if (req.url.path.endsWith('/approot')) return response({'id': 'root'});
      if (req.method == 'POST') {
        expect(req.url.path, endsWith('/createUploadSession'));
        if (rejectNext) {
          rejectNext = false;
          return response({}, 412);
        }
        if (content != null) {
          expect(req.headers['if-match'], etag);
        }
        expect(
          jsonDecode(req.body)['item']['@microsoft.graph.conflictBehavior'],
          content == null ? 'fail' : 'replace',
        );
        return response({'uploadUrl': 'https://fixture.up.1drv.com/synthetic'});
      }
      if (req.url.path.endsWith('/items/item')) {
        expect(
          req.url.queryParameters[r'$select'],
          'id,@microsoft.graph.downloadUrl',
        );
        return response({
          'id': 'item',
          '@microsoft.graph.downloadUrl':
              'https://fixture.files.1drv.com/synthetic',
        });
      }
      expect(req.url.path, contains('school-records-v080-v1.json'));
      if (content == null) return response({}, 404);
      if (req.headers['if-none-match'] == etag) return http.Response('', 304);
      // Deliberately omit the path-based URL annotation.
      return response({
        'id': 'item',
        'eTag': etag,
        'size': utf8.encode(content!).length,
      });
    }
    expect(req.headers.containsKey('authorization'), isFalse);
    if (req.url.host == 'fixture.up.1drv.com') {
      expect(req.method, 'PUT');
      putAttempts++;
      if (loseCommitResponse && !applyBeforeLoss) return response({}, 404);
      final next = utf8.decode(req.bodyBytes);
      expect(
        req.headers['content-range'],
        'bytes 0-${req.bodyBytes.length - 1}/${req.bodyBytes.length}',
      );
      JStudiosV080CloudDocument.parse(
        next,
        user.tenantId,
        user.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      content = next;
      version++;
      writes++;
      if (loseCommitResponse) return response({}, 404);
      return response({'id': 'item'}, 201);
    }
    expect(req.url.host, 'fixture.files.1drv.com');
    expect(req.method, 'GET');
    return http.Response(
      content!,
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

class FaultStorage implements SyncStorage, SyncPendingWriteStorage {
  FaultStorage(this.real);
  final SqliteSyncStorage real;
  bool missingBase = false;
  bool transientFailure = false;
  bool rejectBackup = false;
  bool rejectPending = false;
  @override
  Future<String?> readPendingWrite(String scope) =>
      real.readPendingWrite(scope);
  @override
  Future<void> preparePendingWrite(String scope, List<int> bytes) async {
    if (rejectPending) throw const SyncStorageUnavailable();
    await real.preparePendingWrite(scope, bytes);
  }

  @override
  Future<void> clearPendingWrite(String scope, String expected) =>
      real.clearPendingWrite(scope, expected);
  @override
  Future<String?> readBase(String scope) async =>
      missingBase ? null : real.readBase(scope);
  @override
  Future<void> writeBase(String scope, List<int> bytes) =>
      real.writeBase(scope, bytes);
  @override
  Future<String> writeBackup(
    String scope,
    String prefix,
    List<int> bytes,
  ) async {
    if (transientFailure) {
      transientFailure = false;
      throw Exception('synthetic local failure');
    }
    if (rejectBackup) throw const SyncStorageUnavailable();
    return real.writeBackup(scope, prefix, bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late JStudiosSchoolRepository local, remote;
  late SqliteSyncStorage storage;
  late FaultStorage guarded;
  late FixtureCloud cloud;
  late JStudiosV080SyncService service;
  late int first, second;
  late String scope;
  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    root = await Directory.systemTemp.createTemp('skolary-synthetic-sync-');
    local = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      rootDirectory: path.join(root.path, 'local'),
      factory: ffi.databaseFactoryFfi,
    );
    remote = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      rootDirectory: path.join(root.path, 'remote'),
      factory: ffi.databaseFactoryFfi,
    );
    scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(local.accountScope)!
        .group(1)!;
    storage = await SqliteSyncStorage.open(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: path.join(root.path, 'skolary_sync_probe_v1_$scope.sqlite'),
    );
    guarded = FaultStorage(storage);
    cloud = FixtureCloud();
    service = JStudiosV080SyncService.syntheticProbe(
      repositoryProvider: local.share,
      storage: guarded,
      client: cloud.client,
    );
    first = await local.addSubject('Synthetic A');
    second = await local.addSubject('Synthetic B');
    final initial = await service.run(perform: true);
    expect(
      initial.status,
      JStudiosV080SyncStatus.current,
      reason: initial.message,
    );
    expect(cloud.writes, 1);
    expect(
      cloud.document.snapshot.fingerprint,
      (await snapshot(local)).fingerprint,
    );
    expect(
      await service.lastConfirmedFingerprint(),
      (await snapshot(local)).fingerprint,
    );
    expect(await storage.readPendingWrite(scope), isNull);
    await remote.importSyncTables(
      cloud.document.snapshot.tables,
      expectedLocalFingerprint: (await snapshot(remote)).fingerprint,
    );
  });
  tearDown(() async {
    service.dispose();
    cloud.client.close();
    await storage.close();
    await local.close();
    await remote.close();
    await root.delete(recursive: true);
  });
  Future<void> changeRemote(int id, String name) async {
    await remote.updateSubject(id, name: name, category: 'regular');
    cloud.change(await snapshot(remote));
  }

  test('L03 then cloud download converges without a repeated write', () async {
    final before = await snapshot(local);
    await changeRemote(first, 'Cloud changed A');
    final cloudVersion = cloud.etag;
    guarded.transientFailure = true;
    final failed = await service.run(perform: true);
    expect(failed.message, contains('L03'));
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    final preview = await service.run(perform: false);
    expect(preview.message, contains('Herunterladen'));
    for (var i = 0; i < 3; i++) {
      final result = await service.run(perform: true);
      expect(result.status, JStudiosV080SyncStatus.current);
      expect(
        await service.lastConfirmedFingerprint(),
        cloud.document.snapshot.fingerprint,
      );
      expect(
        (await snapshot(local)).fingerprint,
        cloud.document.snapshot.fingerprint,
      );
      expect(cloud.etag, cloudVersion);
      expect(cloud.writes, 1);
    }
  });
  test('remote-only update imports after verified recovery copy', () async {
    final before = await snapshot(local);
    await changeRemote(first, 'Cloud changed A');
    final result = await service.run(perform: true);
    expect(
      result.status,
      JStudiosV080SyncStatus.current,
      reason: result.message,
    );
    expect(
      (await snapshot(local)).fingerprint,
      cloud.document.snapshot.fingerprint,
    );
    final backup = jsonDecode(
      (await storage.readBackup(scope, result.backupPath!))!,
    );
    expect(backup['fingerprint'], before.fingerprint);
    expect(cloud.writes, 1);
  });
  test('independent edits merge and retain pre-merge recovery', () async {
    await local.updateSubject(
      first,
      name: 'Local changed A',
      category: 'regular',
    );
    final before = await snapshot(local);
    await changeRemote(second, 'Cloud changed B');
    final result = await service.run(perform: true);
    expect(
      result.status,
      JStudiosV080SyncStatus.current,
      reason: result.message,
    );
    expect((await local.subjects()).map((s) => s.name).toSet(), {
      'Local changed A',
      'Cloud changed B',
    });
    expect(
      (await snapshot(local)).fingerprint,
      cloud.document.snapshot.fingerprint,
    );
    final backup = jsonDecode(
      (await storage.readBackup(scope, result.backupPath!))!,
    );
    expect(backup['fingerprint'], before.fingerprint);
    expect(cloud.writes, 2);
  });
  test('same-record conflict does not modify either side', () async {
    await local.updateSubject(
      first,
      name: 'Local same row',
      category: 'regular',
    );
    await changeRemote(first, 'Cloud same row');
    final before = await snapshot(local);
    final cloudBefore = cloud.content;
    final result = await service.run(perform: true);
    expect(
      result.status,
      JStudiosV080SyncStatus.conflict,
      reason: result.message,
    );
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    expect(cloud.content, cloudBefore);
    expect(cloud.writes, 1);
  });
  test(
    'evicted merge base blocks automatic upload despite cached marker',
    () async {
      guarded.missingBase = true;
      await local.updateSubject(
        first,
        name: 'New local value',
        category: 'regular',
      );
      final before = await snapshot(local);
      final cloudBefore = cloud.content;
      final result = await service.run(perform: true);
      expect(
        result.status,
        JStudiosV080SyncStatus.conflict,
        reason: result.message,
      );
      expect(cloud.content, cloudBefore);
      expect(cloud.writes, 1);
      expect((await snapshot(local)).fingerprint, before.fingerprint);
    },
  );
  test('recovery storage failure blocks cloud import', () async {
    guarded.rejectBackup = true;
    final before = await snapshot(local);
    await changeRemote(first, 'Remote newer');
    final result = await service.run(perform: true);
    expect(result.status, JStudiosV080SyncStatus.error, reason: result.message);
    expect(result.message, contains('L01'));
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    expect(cloud.writes, 1);
  });
  test(
    'conditional upload rejected by Graph preserves both versions',
    () async {
      await local.updateSubject(
        first,
        name: 'Local pending',
        category: 'regular',
      );
      final before = await snapshot(local);
      final cloudBefore = cloud.content;
      cloud.rejectNext = true;
      final result = await service.run(perform: true);
      expect(
        result.status,
        JStudiosV080SyncStatus.conflict,
        reason: result.message,
      );
      expect(cloud.content, cloudBefore);
      expect(cloud.writes, 1);
      expect((await snapshot(local)).fingerprint, before.fingerprint);
    },
  );
  test('journal failure prevents any upload', () async {
    await local.updateSubject(
      first,
      name: 'Pending local',
      category: 'regular',
    );
    guarded.rejectPending = true;
    final attempts = cloud.putAttempts;
    final result = await service.run(perform: true);
    expect(result.status, JStudiosV080SyncStatus.error);
    expect(cloud.putAttempts, attempts);
    expect(await storage.readPendingWrite(scope), isNull);
  });
  for (final applied in [false, true]) {
    test(
      'lost upload response ($applied) blocks retry and preserves intent',
      () async {
        final confirmed = await service.lastConfirmedFingerprint();
        await local.updateSubject(
          first,
          name: 'Pending local',
          category: 'regular',
        );
        final localBefore = await snapshot(local);
        cloud.loseCommitResponse = true;
        cloud.applyBeforeLoss = applied;
        final failed = await service.run(perform: true);
        expect(failed.status, isNot(JStudiosV080SyncStatus.current));
        final pending = await storage.readPendingWrite(scope);
        expect(pending, isNotNull);
        final attempts = cloud.putAttempts;
        final cloudBefore = cloud.content;
        cloud.loseCommitResponse = false;
        service.dispose();
        service = JStudiosV080SyncService.syntheticProbe(
          repositoryProvider: local.share,
          storage: guarded,
          client: cloud.client,
        );
        final retry = await service.run(perform: true);
        expect(
          retry.status,
          JStudiosV080SyncStatus.conflict,
          reason: retry.message,
        );
        expect(retry.message, contains('W01'));
        expect(
          retry.message,
          contains(
            applied
                ? 'Vorgesehene Version vorhanden'
                : 'Vorheriger Stand unveraendert',
          ),
        );
        expect(cloud.putAttempts, attempts);
        expect(cloud.content, cloudBefore);
        expect(await storage.readPendingWrite(scope), pending);
        expect(await service.lastConfirmedFingerprint(), confirmed);
        expect((await snapshot(local)).fingerprint, localBefore.fingerprint);
      },
    );
  }
  Future<void> prepareLostCommit({bool applied = true}) async {
    await local.updateSubject(
      first,
      name: 'Pending recovery',
      category: 'regular',
    );
    cloud.loseCommitResponse = true;
    cloud.applyBeforeLoss = applied;
    final result = await service.run(perform: true);
    expect(result.status, isNot(JStudiosV080SyncStatus.current));
    expect(await storage.readPendingWrite(scope), isNotNull);
    cloud.loseCommitResponse = false;
  }

  test('explicit recovery confirms committed bytes without another upload or import', () async {
    await prepareLostCommit();
    final pending = await storage.readPendingWrite(scope);
    final oldBase = await service.lastConfirmedFingerprint();
    final before = await snapshot(local);
    final attempts = cloud.putAttempts;
    final review = (await service.reviewPendingWrite())!;
    expect(review.canAcknowledge, isTrue);
    expect(await service.lastConfirmedFingerprint(), oldBase);
    expect(await storage.readPendingWrite(scope), pending);
    final result = await service.acknowledgePendingWrite(review);
    expect(
      result.status,
      JStudiosV080SyncStatus.current,
      reason: result.message,
    );
    expect(await storage.readPendingWrite(scope), isNull);
    expect(await service.lastConfirmedFingerprint(), before.fingerprint);
    expect(cloud.putAttempts, attempts);
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    expect(await service.reviewPendingWrite(), isNull);
    expect(
      (await service.run(perform: true)).status,
      JStudiosV080SyncStatus.current,
    );
    expect(cloud.putAttempts, attempts);
  });

  test(
    'unchanged cloud does not authorize clearing a still uncertain operation',
    () async {
      await prepareLostCommit(applied: false);
      final pending = await storage.readPendingWrite(scope);
      final review = (await service.reviewPendingWrite())!;
      expect(review.canAcknowledge, isFalse);
      expect(review.localMatchesProposal, isTrue);
      await expectLater(
        service.acknowledgePendingWrite(review),
        throwsStateError,
      );
      expect(await storage.readPendingWrite(scope), pending);
      expect(cloud.putAttempts, 2);
    },
  );

  test('local edit after review blocks acknowledgment', () async {
    await prepareLostCommit();
    final oldBase = await service.lastConfirmedFingerprint();
    final pending = await storage.readPendingWrite(scope);
    final review = (await service.reviewPendingWrite())!;
    await local.updateSubject(first, name: 'Later edit', category: 'regular');
    final before = await snapshot(local);
    final result = await service.acknowledgePendingWrite(review);
    expect(
      result.status,
      JStudiosV080SyncStatus.conflict,
      reason: result.message,
    );
    expect(await storage.readPendingWrite(scope), pending);
    expect(await service.lastConfirmedFingerprint(), oldBase);
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    expect(cloud.putAttempts, 2);
  });

  test('new cloud ETag invalidates review even with identical bytes', () async {
    await prepareLostCommit();
    final pending = await storage.readPendingWrite(scope);
    final review = (await service.reviewPendingWrite())!;
    cloud.version++;
    final result = await service.acknowledgePendingWrite(review);
    expect(
      result.status,
      JStudiosV080SyncStatus.conflict,
      reason: result.message,
    );
    expect(await storage.readPendingWrite(scope), pending);
    expect(cloud.putAttempts, 2);
  });

  test(
    'a different service instance cannot acknowledge a stale review',
    () async {
      await prepareLostCommit();
      final pending = await storage.readPendingWrite(scope);
      final review = (await service.reviewPendingWrite())!;
      service.dispose();
      service = JStudiosV080SyncService.syntheticProbe(
        repositoryProvider: local.share,
        storage: guarded,
        client: cloud.client,
      );
      await expectLater(
        service.acknowledgePendingWrite(review),
        throwsStateError,
      );
      expect(await storage.readPendingWrite(scope), pending);
      expect(cloud.putAttempts, 2);
      expect((await service.reviewPendingWrite())!.canAcknowledge, isTrue);
    },
  );

  test('divergent cloud content never authorizes recovery', () async {
    await prepareLostCommit();
    final pending = await storage.readPendingWrite(scope);
    await changeRemote(second, 'Another remote version');
    final review = (await service.reviewPendingWrite())!;
    expect(review.canAcknowledge, isFalse);
    await expectLater(
      service.acknowledgePendingWrite(review),
      throwsStateError,
    );
    expect(await storage.readPendingWrite(scope), pending);
    expect(cloud.putAttempts, 2);
  });
  const mergePassword = 'Synthetic merge rescue phrase';
  Future<void> prepareInterruptedMerge() async {
    await local.updateSubject(
      first,
      name: 'Local merge edit',
      category: 'regular',
    );
    await changeRemote(second, 'Cloud merge edit');
    cloud.loseCommitResponse = true;
    cloud.applyBeforeLoss = true;
    final result = await service.run(perform: true);
    expect(result.status, isNot(JStudiosV080SyncStatus.current));
    cloud.loseCommitResponse = false;
    expect(await storage.readPendingWrite(scope), isNotNull);
    expect(cloud.putAttempts, 2);
    expect((await local.subjects()).map((s) => s.name).toSet(), {
      'Local merge edit',
      'Synthetic B',
    });
    expect(
      cloud.document.snapshot.tables['subjects']!.map((r) => r['name']).toSet(),
      {'Local merge edit', 'Cloud merge edit'},
    );
  }

  test(
    'interrupted merge recovered locally only after exact encrypted rescue',
    () async {
      await prepareInterruptedMerge();
      final pending = await storage.readPendingWrite(scope);
      final localBefore = await snapshot(local);
      final rescue = await SchoolBackupService(local).export(mergePassword);
      final remoteBytes = cloud.content;
      final remoteTag = cloud.etag;
      service.dispose();
      service = JStudiosV080SyncService.syntheticProbe(
        repositoryProvider: local.share,
        storage: guarded,
        client: cloud.client,
      );
      final review = (await service.reviewPendingWrite())!;
      expect(review.canAcknowledge, isFalse);
      expect(review.canRecoverMerge, isTrue);
      final result = await service.recoverPendingMerge(
        review,
        rescue: rescue,
        password: mergePassword,
      );
      expect(
        result.status,
        JStudiosV080SyncStatus.current,
        reason: result.message,
      );
      expect(await storage.readPendingWrite(scope), isNull);
      expect(
        await service.lastConfirmedFingerprint(),
        cloud.document.snapshot.fingerprint,
      );
      expect(
        (await snapshot(local)).fingerprint,
        cloud.document.snapshot.fingerprint,
      );
      expect(cloud.content, remoteBytes);
      expect(cloud.etag, remoteTag);
      expect(cloud.putAttempts, 2);
      expect(
        jsonDecode(
          (await storage.readBackup(scope, result.backupPath!))!,
        )['fingerprint'],
        localBefore.fingerprint,
      );
      expect(pending, isNotNull);
    },
  );

  test('wrong encrypted rescue cannot recover interrupted merge', () async {
    final wrongRescue = await SchoolBackupService(local).export(mergePassword);
    await prepareInterruptedMerge();
    final before = await snapshot(local);
    final pending = await storage.readPendingWrite(scope);
    final oldBase = await service.lastConfirmedFingerprint();
    final review = (await service.reviewPendingWrite())!;
    expect(review.canRecoverMerge, isTrue);
    final result = await service.recoverPendingMerge(
      review,
      rescue: wrongRescue,
      password: mergePassword,
    );
    expect(result.status, JStudiosV080SyncStatus.error);
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    expect(await storage.readPendingWrite(scope), pending);
    expect(await service.lastConfirmedFingerprint(), oldBase);
    expect(cloud.putAttempts, 2);
  });

  test('later local edit blocks merge recovery eligibility', () async {
    await prepareInterruptedMerge();
    await local.updateSubject(
      first,
      name: 'Newer local edit',
      category: 'regular',
    );
    final review = (await service.reviewPendingWrite())!;
    expect(review.canRecoverMerge, isFalse);
    expect(review.canAcknowledge, isFalse);
    expect(cloud.putAttempts, 2);
  });

  test('changed cloud ETag blocks reviewed merge recovery', () async {
    await prepareInterruptedMerge();
    final rescue = await SchoolBackupService(local).export(mergePassword);
    final before = await snapshot(local);
    final pending = await storage.readPendingWrite(scope);
    final review = (await service.reviewPendingWrite())!;
    cloud.version++;
    final result = await service.recoverPendingMerge(
      review,
      rescue: rescue,
      password: mergePassword,
    );
    expect(
      result.status,
      JStudiosV080SyncStatus.conflict,
      reason: result.message,
    );
    expect((await snapshot(local)).fingerprint, before.fingerprint);
    expect(await storage.readPendingWrite(scope), pending);
    expect(cloud.putAttempts, 2);
  });

  test(
    'journal v1 cannot authorize replacing a divergent local database',
    () async {
      await prepareInterruptedMerge();
      final pending = (await storage.readPendingWrite(scope))!;
      final old = jsonDecode(pending) as Map<String, dynamic>;
      expect(old['version'], 2);
      old['version'] = 1;
      old.remove('mergeLocalFingerprint');
      await storage.clearPendingWrite(scope, pending);
      await storage.preparePendingWrite(scope, utf8.encode(jsonEncode(old)));
      final review = (await service.reviewPendingWrite())!;
      expect(review.canRecoverMerge, isFalse);
      expect(review.canAcknowledge, isFalse);
      expect(cloud.putAttempts, 2);
    },
  );
}
