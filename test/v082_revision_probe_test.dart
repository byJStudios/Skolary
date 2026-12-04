import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/sync/revision_transport.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/data/sync/revision_probe_scenario.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';

import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/domain/sync/revision_conflict_review.dart';
import 'package:schul_manager_2/data/storage/sync_storage.dart';

import 'support/revision_probe_cloud.dart';

const nonce = 'a1234567890abcdef1234567890abcde';
const token = 'synthetic-revision-token';
SyncRevision sample(
  RevisionProbeTransport transport, {
  List<String> parents = const [],
  String name = 'A',
}) => SyncRevision.create(
  JStudiosV080CloudDocument(
    tenantId: RevisionProbeTransport.tenant,
    userId: transport.user,
    writer: 'test',
    writtenAt: DateTime.utc(2026, 1, 1),
    snapshot: JStudiosV080Snapshot(
      tables: {
        for (final table in JStudiosV080SafeMerger.keys.keys)
          table: table == 'subjects'
              ? [
                  {'id': 1, 'name': name},
                ]
              : [],
      },
    ),
  ),
  parents,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late RevisionProbeCloud cloud;
  late RevisionProbeTransport transport;
  late bool active;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('skolary-revision-');
    cloud = RevisionProbeCloud(nonce);
    active = true;
    transport = RevisionProbeTransport(
      nonce: nonce,
      client: cloud.client,
      token: token,
      active: () => active,
    );
  });
  tearDown(() async {
    cloud.client.close();
    await root.delete(recursive: true);
  });

  test('six immutable revisions preserve parallel changes and lost response across SQLite reopen', () async {
    final result = await RevisionProbeScenario(
      client: cloud.client,
      factory: ffi.databaseFactoryFfi,
      testRoot: root.path,
    ).run(nonce: nonce, token: token, active: () => active);
    expect(result, nonce);
    expect(cloud.files.length, 6);
    expect(cloud.attempts.values.every((n) => n == 1), isTrue);
    final graph = await transport.load();
    expect(graph.review().status, RevisionReviewStatus.conflict);
    expect(graph.heads.length, 2);
  });
  test(
    'create-only idempotent readback never repeats existing upload',
    () async {
      final rev = sample(transport);
      await transport.create(rev);
      await transport.create(rev);
      expect(cloud.attempts.values.single, 1);
      expect((await transport.read(rev.id))!.raw, rev.raw);
      cloud.omitSignedUrl = true;
      expect((await transport.read(rev.id))!.raw, rev.raw);
    },
  );
  test('pagination and foreign continuation fail closed without credential disclosure', () async {
    final rev = sample(transport);
    await transport.create(rev);
    expect((await transport.load()).ids, {rev.id});
    cloud.foreignContinuation = true;
    await expectLater(transport.load(), throwsStateError);
  });
  test('corrupt content and disappearing revision fail closed', () async {
    final rev = sample(transport);
    await transport.create(rev);
    cloud.corruptDownload = true;
    await expectLater(transport.read(rev.id), throwsFormatException);
    cloud.corruptDownload = false;
    cloud.omitLast = true;
    await expectLater(
      transport.load(previouslySeen: {rev.id}),
      throwsStateError,
    );
  });
  test('no cloud writes after session closes', () async {
    final rev = sample(transport);
    active = false;
    await expectLater(transport.create(rev), throwsStateError);
    expect(cloud.requests, 0);
  });
  test('wrong logical account and bad IDs never reach cloud', () async {
    final other = RevisionProbeTransport(
      nonce: 'b1234567890abcdef1234567890abcde',
      client: cloud.client,
      token: token,
      active: () => true,
    );
    await expectLater(transport.create(sample(other)), throwsStateError);
    await expectLater(
      transport.read('school-records-v080-v1.json'),
      throwsArgumentError,
    );
    expect(cloud.attempts, isEmpty);
  });
  test(
    'uncommitted missing revision leaves journal locked without replay',
    () async {
      final a = await ReplicaFixture.open(root.path, 'a', transport);
      try {
        await a.repo.addSubject('A');
        cloud.rejectCommit = true;
        expect(
          (await a.service.initialize()).status,
          RevisionReplicaStatus.pending,
        );
        final pending = await a.store.readPendingWrite(a.store.scope);
        expect(pending, isNotNull);
        expect(
          (await a.service.inspectPending()).status,
          RevisionPendingStatus.writeUnconfirmed,
        );
        expect(await a.store.readPendingWrite(a.store.scope), pending);
        cloud.rejectCommit = false;
        expect((await a.service.run()).status, RevisionReplicaStatus.pending);
        expect(
          (await a.service.initialize()).status,
          RevisionReplicaStatus.pending,
        );
        expect(cloud.attempts.values.single, 1);
        expect(await a.store.readPendingWrite(a.store.scope), pending);
        expect(await a.store.readBase(a.store.scope), isNull);
      } finally {
        await a.close();
      }
    },
  );
  test(
    'edit during upload becomes a later revision, never overwritten',
    () async {
      final a = await ReplicaFixture.open(root.path, 'a', transport);
      try {
        final id = await a.repo.addSubject('A');
        expect(
          (await a.service.initialize()).status,
          RevisionReplicaStatus.published,
        );
        await a.repo.updateSubject(
          id,
          name: 'Before upload',
          category: 'regular',
        );
        cloud.beforePut = () async {
          cloud.beforePut = null;
          await a.repo.updateSubject(
            id,
            name: 'During upload',
            category: 'regular',
          );
        };
        expect((await a.service.run()).status, RevisionReplicaStatus.published);
        expect((await a.repo.subjects()).single.name, 'During upload');
        expect(
          (await transport.load())
              .review()
              .snapshot!
              .tables['subjects']!
              .single['name'],
          'Before upload',
        );
        expect((await a.service.run()).status, RevisionReplicaStatus.published);
        expect(
          (await transport.load())
              .review()
              .snapshot!
              .tables['subjects']!
              .single['name'],
          'During upload',
        );
        expect(cloud.files.length, 3);
      } finally {
        await a.close();
      }
    },
  );
  test('changed ETag during download is not accepted as a revision', () async {
    final rev = sample(transport);
    await transport.create(rev);
    cloud.mutateAfterDownload = true;
    await expectLater(transport.read(rev.id), throwsStateError);
  });
  test('verified revision cache avoids repeated content downloads', () async {
    final root = sample(transport);
    await transport.create(root);
    await transport.load();
    final count = cloud.downloads;
    expect((await transport.load(previouslySeen: {root.id})).ids, {root.id});
    expect(cloud.downloads, count);
    final child = sample(transport, parents: [root.id], name: 'B');
    await transport.create(child);
    final before = cloud.downloads;
    expect((await transport.load(previouslySeen: {root.id})).heads, [child.id]);
    expect(cloud.downloads, before + 1);
    cloud.changeMetadata = true;
    final changed = cloud.downloads;
    await transport.load(previouslySeen: {root.id, child.id});
    expect(cloud.downloads, changed + 2);
    cloud.omitListingVersions = true;
    final missing = cloud.downloads;
    await transport.load();
    expect(cloud.downloads, missing + 2);
  });
  test(
    'concurrent listings serialize without duplicate content download',
    () async {
      final rev = sample(transport);
      await transport.create(rev);
      final before = cloud.downloads;
      final results = await Future.wait([
        transport.load(),
        transport.load(previouslySeen: {rev.id}),
      ]);
      expect(results.map((g) => g.ids), everyElement({rev.id}));
      expect(cloud.downloads, before + 1);
    },
  );
  test(
    'inconsistent listing size fails even with valid content digest',
    () async {
      final rev = sample(transport);
      await transport.create(rev);
      await transport.load();
      cloud.listingSizeAdjustment = 1;
      await expectLater(transport.load(), throwsStateError);
      cloud.listingSizeAdjustment = 0;
      expect((await transport.load()).ids, {rev.id});
    },
  );
  test('account reader has no replica write interface and rejects a different drive', () async {
    const identity = MicrosoftUser(
      id: 'mock-account',
      tenantId: 'mock-tenant',
      email: 'mock@example.invalid',
      displayName: 'Mock',
    );
    final accountCloud = RevisionProbeCloud(
      nonce,
      accountUser: identity.id,
      productionNamespace: true,
    );
    final account = RevisionAccountReadTransport(
      identity: identity,
      client: accountCloud.client,
      token: token,
      active: () => active,
    );
    try {
      expect(account, isNot(isA<RevisionTransport>()));
      final original = sample(transport).document;
      final rev = SyncRevision.create(
        JStudiosV080CloudDocument(
          tenantId: identity.tenantId,
          userId: identity.id,
          snapshot: original.snapshot,
          writer: 'mock',
          writtenAt: original.writtenAt,
        ),
        [],
      );
      accountCloud.files[rev.filename] = rev.raw;
      expect((await account.load()).ids, {rev.id});
      expect((await account.read(rev.id))!.raw, rev.raw);
      expect(accountCloud.attempts, isEmpty);
      accountCloud.driveId = 'changed-drive';
      await expectLater(account.load(), throwsStateError);
      expect(accountCloud.attempts, isEmpty);
    } finally {
      accountCloud.client.close();
    }
  });
  test(
    'account reader rejects foreign Graph user before accessing app folder',
    () async {
      final accountCloud = RevisionProbeCloud(
        nonce,
        accountUser: 'foreign-user',
        productionNamespace: true,
      );
      final account = RevisionAccountReadTransport(
        identity: const MicrosoftUser(
          id: 'expected-user',
          tenantId: 'mock-tenant',
          email: 'mock@example.invalid',
          displayName: 'Mock',
        ),
        client: accountCloud.client,
        token: token,
        active: () => active,
      );
      try {
        await expectLater(account.load(), throwsStateError);
        expect(accountCloud.requests, 1);
        expect(accountCloud.downloads, 0);
        expect(accountCloud.attempts, isEmpty);
      } finally {
        accountCloud.client.close();
      }
    },
  );
  test('cache never masks a disappeared known revision', () async {
    final root = sample(transport);
    await transport.create(root);
    await transport.load();
    cloud.omitLast = true;
    await expectLater(
      transport.load(previouslySeen: {root.id}),
      throwsStateError,
    );
  });
  test('explicit conflict resolution preserves independent edits and both immutable branches', () async {
    final a = await ReplicaFixture.open(root.path, 'a', transport);
    final b = await ReplicaFixture.open(root.path, 'b', transport);
    try {
      final id = await a.repo.addSubject('A');
      final idB = await a.repo.addSubject('B');
      await a.service.initialize();
      await b.service.run();
      await a.repo.updateSubject(id, name: 'A-left', category: 'regular');
      await b.repo.updateSubject(id, name: 'A-right', category: 'regular');
      await b.repo.updateSubject(
        idB,
        name: 'B-independent',
        category: 'regular',
      );
      await Future.wait([a.service.run(), b.service.run()]);
      expect((await a.service.run()).status, RevisionReplicaStatus.conflict);
      final review = (await a.service.previewConflict())!;
      expect(review.conflicts.length, 1);
      expect(review.conflicts.single.table, 'subjects');
      final choice = review.conflicts.single.first!['name'] == 'A-left'
          ? RevisionConflictChoice.first
          : RevisionConflictChoice.second;
      final key = review.conflicts.single.key;
      expect(
        (await a.service.resolveConflict(
          ticket: 'wrong',
          choices: {key: choice},
        )).status,
        RevisionReplicaStatus.conflict,
      );
      expect(
        (await a.service.resolveConflict(
          ticket: review.ticket,
          choices: {},
        )).status,
        RevisionReplicaStatus.blocked,
      );
      expect(cloud.files.length, 3);
      expect(
        (await a.service.resolveConflict(
          ticket: review.ticket,
          choices: {key: choice},
        )).status,
        RevisionReplicaStatus.published,
      );
      expect(cloud.files.length, 4);
      expect((await a.service.run()).status, RevisionReplicaStatus.received);
      expect((await b.service.run()).status, RevisionReplicaStatus.received);
      expect((await a.repo.subjects()).map((s) => s.name).toSet(), {
        'A-left',
        'B-independent',
      });
      expect(
        (await a.snapshot()).fingerprint,
        (await b.snapshot()).fingerprint,
      );
    } finally {
      await a.close();
      await b.close();
    }
  });
  test('conflict review invalidated by new local edit', () async {
    final a = await ReplicaFixture.open(root.path, 'a', transport);
    final b = await ReplicaFixture.open(root.path, 'b', transport);
    try {
      final id = await a.repo.addSubject('A');
      await a.service.initialize();
      await b.service.run();
      await a.repo.updateSubject(id, name: 'A-left', category: 'regular');
      await b.repo.updateSubject(id, name: 'A-right', category: 'regular');
      await Future.wait([a.service.run(), b.service.run()]);
      final review = (await a.service.previewConflict())!;
      await a.repo.updateSubject(id, name: 'Newer local', category: 'regular');
      expect(await a.service.previewConflict(), isNull);
      expect(
        (await a.service.resolveConflict(
          ticket: review.ticket,
          choices: {review.conflicts.single.key: RevisionConflictChoice.first},
        )).status,
        RevisionReplicaStatus.conflict,
      );
      expect((await a.repo.subjects()).single.name, 'Newer local');
      expect(cloud.files.length, 3);
    } finally {
      await a.close();
      await b.close();
    }
  });
  test(
    'signed revision URLs never dispatch to arbitrary HTTPS hosts',
    () async {
      final rev = sample(transport);
      for (final url in [
        'https://attacker.example.invalid/receive',
        'https://fixture.up.1drv.com.attacker.invalid/receive',
        'https://127.0.0.1/receive',
        'https://fixture.up.1drv.com:444/receive',
        'https://user@fixture.up.1drv.com/receive',
        'https://fixture.up.1drv.com/receive#fragment',
      ]) {
        cloud.uploadUrlOverride = url;
        await expectLater(transport.create(rev), throwsFormatException);
        expect(cloud.attempts, isEmpty);
        expect(cloud.files, isEmpty);
      }
      cloud.uploadUrlOverride = null;
      await transport.create(rev);
      final downloads = cloud.downloads;
      cloud.downloadUrlOverride = 'https://unrelated.example.invalid/signed';
      await expectLater(transport.read(rev.id), throwsFormatException);
      expect(cloud.downloads, downloads);
    },
  );

  test(
    'listing item identity must match before any fresh content download',
    () async {
      final rev = sample(transport);
      await transport.create(rev);
      final before = cloud.downloads;
      cloud.metadataItemOverride = 'another-item-with-same-size';
      await expectLater(transport.load(), throwsStateError);
      expect(cloud.downloads, before);
      cloud.metadataItemOverride = null;
      expect((await transport.load()).ids, {rev.id});
    },
  );

  test(
    'foreign parent metadata, redirect and oversized download rejected',
    () async {
      final rev = sample(transport);
      await transport.create(rev);
      final before = cloud.downloads;
      cloud.metadataParentOverride = 'unrelated-root';
      await expectLater(transport.read(rev.id), throwsStateError);
      expect(cloud.downloads, before);
      cloud.metadataParentOverride = null;
      cloud.redirectDownload = true;
      await expectLater(transport.read(rev.id), throwsFormatException);
      cloud.redirectDownload = false;
      cloud.downloadBodyOverride = '${rev.raw}extra';
      await expectLater(transport.read(rev.id), throwsFormatException);
      cloud.downloadBodyOverride = null;
      expect((await transport.read(rev.id))!.raw, rev.raw);
    },
  );

  test(
    'UTF-8 BOM never disappears from immutable content verification',
    () async {
      final rev = sample(transport);
      await transport.create(rev);
      cloud.files[cloud.name(rev.id)] = '\uFEFF${rev.raw}';
      await expectLater(transport.read(rev.id), throwsFormatException);
    },
  );

  test('signed address validation refuses insecure upload location', () async {
    var writes = 0;
    final client = MockClient((req) async {
      if (req.method == 'PUT') {
        writes++;
        return http.Response('', 200);
      }
      if (req.url.path.endsWith('/approot')) {
        return http.Response(jsonEncode({'id': 'root'}), 200);
      }
      if (req.method == 'POST') {
        return http.Response(
          jsonEncode({'uploadUrl': 'http://unsafe.example/file'}),
          200,
        );
      }
      return http.Response('', 404);
    });
    try {
      final t = RevisionProbeTransport(
        nonce: nonce,
        client: client,
        token: token,
        active: () => true,
      );
      await expectLater(t.create(sample(t)), throwsFormatException);
      expect(writes, 0);
    } finally {
      client.close();
    }
  });
  test(
    'two SQLite replicas independently edit, converge via deterministic merge',
    () async {
      final a = await ReplicaFixture.open(root.path, 'a', transport);
      final b = await ReplicaFixture.open(root.path, 'b', transport);
      try {
        final subjectA = await a.repo.addSubject('A');
        final subjectB = await a.repo.addSubject('B');
        expect(
          (await a.service.initialize()).status,
          RevisionReplicaStatus.published,
        );
        expect((await b.service.run()).status, RevisionReplicaStatus.received);
        expect((await b.service.run()).status, RevisionReplicaStatus.current);
        await a.repo.updateSubject(
          subjectA,
          name: 'Local A',
          category: 'regular',
        );
        await b.repo.updateSubject(
          subjectB,
          name: 'Local B',
          category: 'regular',
        );
        final writes = await Future.wait([a.service.run(), b.service.run()]);
        expect(
          writes.map((r) => r.status),
          everyElement(RevisionReplicaStatus.published),
        );
        final graph = await transport.load();
        expect(graph.ids.length, 3);
        expect(graph.review().status, RevisionReviewStatus.mergeCandidate);
        final merge = graph.deterministicMerge();
        final reverse = SyncRevisionGraph(
          graph.ids.map((id) => graph[id]!).toList().reversed,
          tenant: RevisionProbeTransport.tenant,
          user: transport.user,
        );
        expect(reverse.deterministicMerge().raw, merge.raw);
        expect((await a.service.run()).status, RevisionReplicaStatus.published);
        expect((await b.service.run()).status, RevisionReplicaStatus.received);
        expect((await a.service.run()).status, RevisionReplicaStatus.received);
        expect(
          (await a.snapshot()).fingerprint,
          (await b.snapshot()).fingerprint,
        );
        expect((await a.repo.subjects()).map((s) => s.name).toSet(), {
          'Local A',
          'Local B',
        });
        expect((await transport.load()).heads, [merge.id]);
        expect(cloud.attempts.values.every((n) => n == 1), isTrue);
      } finally {
        await a.close();
        await b.close();
      }
    },
  );

  test('pending local receive survives interruption and completes without second import', () async {
    final a = await ReplicaFixture.open(root.path, 'a', transport);
    final b = await ReplicaFixture.open(root.path, 'b', transport);
    try {
      await a.repo.addSubject('A');
      expect(
        (await a.service.initialize()).status,
        RevisionReplicaStatus.published,
      );
      var checks = 0;
      final paused = RevisionReplicaService(
        transport: transport,
        repository: b.repo,
        storage: b.store,
        writer: 'b',
        mayImport: () => ++checks <= 2,
      );
      expect((await paused.run()).status, RevisionReplicaStatus.paused);
      final pending = (await b.store.readPendingWrite(b.store.scope))!;
      final content = jsonDecode(pending)['revision'] as String;
      final rev = SyncRevision.parse(
        content,
        expectedId: SyncRevision.digest(content),
        tenant: RevisionProbeTransport.tenant,
        user: transport.user,
        tables: JStudiosSchoolRepository.syncTables.toSet(),
      );
      expect((await b.repo.subjects()).isEmpty, isTrue);
      expect(
        (await b.service.inspectPending()).status,
        RevisionPendingStatus.receiveReady,
      );
      expect(await b.store.readPendingWrite(b.store.scope), pending);
      // Simulate process loss after SQL commit but before the lineage commit.
      await b.repo.importSyncTables(
        rev.document.snapshot.tables,
        expectedLocalFingerprint: (await b.snapshot()).fingerprint,
      );
      final writes = cloud.attempts.values.reduce((a, b) => a + b);
      expect(
        (await b.service.inspectPending()).status,
        RevisionPendingStatus.receiveApplied,
      );
      final recovered = await b.service.run();
      expect(recovered.status, RevisionReplicaStatus.received);
      expect(recovered.imported, isFalse);
      expect(await b.store.readPendingWrite(b.store.scope), isNull);
      expect(
        jsonDecode((await b.store.readBase(b.store.scope))!)['base'],
        rev.id,
      );
      expect(cloud.attempts.values.reduce((a, b) => a + b), writes);
    } finally {
      await a.close();
      await b.close();
    }
  });

  test(
    'newer local edit after interrupted receive prevents overwrite',
    () async {
      final a = await ReplicaFixture.open(root.path, 'a', transport);
      final b = await ReplicaFixture.open(root.path, 'b', transport);
      try {
        await a.repo.addSubject('A');
        await a.service.initialize();
        var checks = 0;
        final paused = RevisionReplicaService(
          transport: transport,
          repository: b.repo,
          storage: b.store,
          writer: 'b',
          mayImport: () => ++checks <= 2,
        );
        expect((await paused.run()).status, RevisionReplicaStatus.paused);
        await b.repo.addSubject('New local');
        expect(
          (await b.service.inspectPending()).status,
          RevisionPendingStatus.receiveDiverged,
        );
        expect((await b.service.run()).status, RevisionReplicaStatus.conflict);
        expect((await b.repo.subjects()).single.name, 'New local');
        expect(await b.store.readPendingWrite(b.store.scope), isNotNull);
      } finally {
        await a.close();
        await b.close();
      }
    },
  );
  test(
    'empty local reset or missing observed revision does not publish deletion',
    () async {
      final a = await ReplicaFixture.open(root.path, 'a', transport);
      try {
        await a.repo.addSubject('A');
        await a.service.initialize();
        final empty = JStudiosV080Snapshot(
          tables: {
            for (final table in JStudiosSchoolRepository.syncTables) table: [],
          },
        );
        await a.repo.importSyncTables(
          empty.tables,
          expectedLocalFingerprint: (await a.snapshot()).fingerprint,
        );
        expect((await a.service.run()).status, RevisionReplicaStatus.conflict);
        expect(cloud.attempts.values.single, 1);
        cloud.omitLast = true;
        expect((await a.service.run()).status, RevisionReplicaStatus.blocked);
        expect(cloud.attempts.values.single, 1);
      } finally {
        await a.close();
      }
    },
  );
  test('state and journal update require exact previous versions in one transaction', () async {
    final a = await ReplicaFixture.open(root.path, 'a', transport);
    try {
      final scope = a.store.scope;
      await a.store.prepareRevisionIntent(
        scope,
        expectedBase: null,
        bytes: utf8.encode('intent'),
      );
      await expectLater(
        a.store.completeRevisionIntent(
          scope,
          expectedBase: null,
          expectedPending: 'wrong',
          bytes: utf8.encode('base'),
        ),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect(await a.store.readBase(scope), isNull);
      expect(await a.store.readPendingWrite(scope), 'intent');
      await a.store.completeRevisionIntent(
        scope,
        expectedBase: null,
        expectedPending: 'intent',
        bytes: utf8.encode('base'),
      );
      expect(await a.store.readBase(scope), 'base');
      expect(await a.store.readPendingWrite(scope), isNull);
      await expectLater(
        a.store.prepareRevisionIntent(
          scope,
          expectedBase: null,
          bytes: utf8.encode('new'),
        ),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect(await a.store.readBase(scope), 'base');
    } finally {
      await a.close();
    }
  });
  test('documented canonical drive children continuation permitted only for same root', () async {
    await transport.create(sample(transport));
    cloud.useCanonicalContinuation = true;
    expect((await transport.load()).ids.length, 1);
  });
}

class ReplicaFixture {
  ReplicaFixture(this.repo, this.store, this.service);
  final JStudiosSchoolRepository repo;
  final SqliteSyncStorage store;
  final RevisionReplicaService service;
  static Future<ReplicaFixture> open(
    String root,
    String writer,
    RevisionProbeTransport transport,
  ) async {
    final folder = path.join(root, writer);
    final repo = await JStudiosSchoolRepository.open(
      tenantId: RevisionProbeTransport.tenant,
      userId: transport.user,
      rootDirectory: folder,
      factory: ffi.databaseFactoryFfi,
    );
    final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(repo.accountScope)!
        .group(1)!;
    final store = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: path.join(folder, 'skolary_revision_v1_$scope.sqlite'),
    );
    return ReplicaFixture(
      repo,
      store,
      RevisionReplicaService(
        transport: transport,
        repository: repo,
        storage: store,
        writer: writer,
        mayImport: () => true,
      ),
    );
  }

  Future<JStudiosV080Snapshot> snapshot() async =>
      JStudiosV080Snapshot(tables: await repo.exportSyncTables());
  Future<void> close() async {
    try {
      await store.close();
    } finally {
      await repo.close();
    }
  }
}
