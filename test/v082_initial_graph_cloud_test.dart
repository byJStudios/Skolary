import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/backup/school_backup_service.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/synthetic_initial_graph_cloud.dart';
import 'package:schul_manager_2/data/sync/synthetic_initial_graph_inventory.dart';
import 'package:schul_manager_2/data/sync/synthetic_initial_legacy_publisher.dart';

import 'v082_initial_graph_inventory_test.dart' as graph;

class CloudFixture extends graph.Fixture {
  String raw = '';
  int creates = 0, reads = 0;
  bool loseResponse = false;
  void Function()? competing;
  Future<http.StreamedResponse> Function(Uri, String)? overrideRead;

  void setLegacy(String content, {String etag = 'v1'}) {
    raw = content;
    entries = [
      graph.item(graph.legacyName, etag: etag, size: utf8.encode(raw).length),
    ];
  }

  Future<http.StreamedResponse> read(Uri uri, String etag) async {
    reads++;
    expect(uri.scheme, 'https');
    expect(uri.host, 'graph.microsoft.com');
    expect(uri.pathSegments, [
      'v1.0',
      'drives',
      drive,
      'items',
      'file-id',
      'content',
    ]);
    expect(uri.hasQuery, isFalse);
    if (overrideRead != null) return overrideRead!(uri, etag);
    final entry = entries.single;
    expect(etag, entry['eTag']);
    final bytes = utf8.encode(raw);
    return http.StreamedResponse(
      Stream.value(bytes),
      200,
      contentLength: bytes.length,
      headers: {'etag': etag},
    );
  }

  // This is a synchronous compare-and-create operation in memory.
  // The competing hook runs before the final compare, never after it.
  bool create({
    required InitialGraphIdentity identity,
    required String drive,
    required String root,
    required String raw,
  }) {
    creates++;
    competing?.call();
    if (!active ||
        current != identity ||
        me != identity.user ||
        this.drive != drive ||
        this.root != root ||
        entries.isNotEmpty) {
      throw StateError('Fixture competing create or scope change.');
    }
    setLegacy(raw);
    if (loseResponse) throw StateError('Fixture response lost.');
    return true;
  }

  SyntheticInitialGraphCloud bridge() => SyntheticInitialGraphCloud(
    inventory: reader(),
    readFixtureContent: read,
    createFixture: create,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);

  test('vacancy is observation only, no read or create', () async {
    final f = CloudFixture();
    expect((await f.bridge().inspect()).vacant, isTrue);
    expect(f.reads, 0);
    expect(f.creates, 0);
  });
  test('unknown and incomplete inventories never become vacant', () async {
    final f = CloudFixture()..entries = [graph.item('unknown.txt')];
    final c = f.bridge();
    final occupied = await c.inspect();
    expect(occupied.vacant, isFalse);
    expect(occupied.hasRevisionEvidence, isTrue);
    f.countOverride = 2;
    final blocked = await c.inspect();
    expect(blocked.vacant, isFalse);
    expect(blocked.hasRevisionEvidence, isTrue);
    expect(f.reads, 0);
    expect(f.creates, 0);
  });
  test('legacy content requires exact item, ETag and UTF-8 bytes', () async {
    final f = CloudFixture()..setLegacy('fixture \u0410');
    final state = await f.bridge().inspect();
    expect(state.vacant, isFalse);
    expect(state.legacy, (itemId: 'file-id', etag: 'v1', raw: f.raw));
    expect(f.reads, 1);
    expect(f.scopeReads, 6);
  });
  for (final kind in [
    'redirect',
    'etag',
    'missingEtag',
    'oversize',
    'truncated',
    'malformed',
    'bom',
    'length',
    'drift',
    'revoked',
  ]) {
    test('content failure stays blocked: $kind', () async {
      final f = CloudFixture()..setLegacy('test');
      final c = f.bridge();
      f.overrideRead = (uri, etag) async {
        List<int> bytes = utf8.encode(f.raw);
        var status = 200;
        var headers = {'etag': etag};
        int? length;
        switch (kind) {
          case 'redirect':
            status = 302;
          case 'etag':
            headers = {'etag': 'foreign'};
          case 'missingEtag':
            headers = {};
          case 'oversize':
            bytes = [1, 2, 3, 4, 5];
          case 'truncated':
            bytes = [1, 2, 3];
          case 'malformed':
            bytes = [255, 255, 255, 255];
          case 'bom':
            bytes = [239, 187, 191, 116];
          case 'length':
            length = 99;
          case 'drift':
            f.setLegacy('next', etag: 'v2');
          case 'revoked':
            f.active = false;
        }
        return http.StreamedResponse(
          Stream.value(bytes),
          status,
          headers: headers,
          contentLength: length,
        );
      };
      final state = await c.inspect();
      expect(state.vacant, isFalse);
      expect(state.hasRevisionEvidence, isTrue);
      expect(state.legacy, isNull);
      expect(f.creates, 0);
      if (kind == 'revoked') {
        f.active = true;
        expect((await c.inspect()).vacant, isFalse);
        expect(c.active, isFalse);
      }
    });
  }
  test(
    'atomic create rejects a competing artifact and never retries',
    () async {
      final f = CloudFixture();
      final c = f.bridge();
      f.competing = () => f.entries = [graph.item('unknown.txt')];
      Future<void> create() =>
          c.createOnly(expectedDrive: f.drive, expectedRoot: f.root, raw: '{}');
      await expectLater(create(), throwsStateError);
      expect(f.entries.single['name'], 'unknown.txt');
      f.entries.clear();
      await expectLater(create(), throwsStateError);
      expect(f.creates, 1);
    },
  );
  test('create scope mismatch never dispatches', () async {
    final f = CloudFixture();
    final c = f.bridge();
    await expectLater(
      c.createOnly(expectedDrive: 'wrong', expectedRoot: f.root, raw: '{}'),
      throwsStateError,
    );
    expect(f.creates, 0);
  });
  test('parallel inspections fail closed rather than overlap', () async {
    final f = CloudFixture()..setLegacy('test');
    final c = f.bridge();
    final entered = Completer<void>();
    final release = Completer<void>();
    f.overrideRead = (uri, etag) async {
      entered.complete();
      await release.future;
      return http.StreamedResponse(
        Stream.value(utf8.encode(f.raw)),
        200,
        headers: {'etag': etag},
      );
    };
    final first = c.inspect();
    await entered.future;
    expect((await c.inspect()).hasRevisionEvidence, isTrue);
    await expectLater(
      c.createOnly(expectedDrive: f.drive, expectedRoot: f.root, raw: '{}'),
      throwsStateError,
    );
    release.complete();
    expect((await first).legacy!.raw, f.raw);
    expect(f.creates, 0);
  });

  group('real SQLite one-shot publisher + synthetic Graph bridge', () {
    late Directory dir;
    late SqliteSyncStorage storage;
    late JStudiosSchoolRepository repo;
    late CloudFixture f;
    late String scope;
    const password = 'Synthetic-Backup-Password-123';
    SyntheticInitialLegacyPublisher publisher(
      SyntheticInitialGraphCloud cloud,
    ) => SyntheticInitialLegacyPublisher(
      cloud: cloud,
      repository: repo,
      storage: storage,
      authorized: () => true,
      legacyQuiescent: () => true,
      pendingLegacyWrite: () async => false,
    );
    setUp(() async {
      f = CloudFixture();
      dir = await Directory.systemTemp.createTemp('initial-graph-bridge-');
      scope = JStudiosSchoolRepository.scopedFileName(
        graph.identity.tenant,
        graph.identity.user,
      ).substring(7, 71);
      storage = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
      );
      repo = await JStudiosSchoolRepository.open(
        tenantId: graph.identity.tenant,
        userId: graph.identity.user,
        rootDirectory: dir.path,
        factory: ffi.databaseFactoryFfi,
      );
      await storage.recordCutoverIntent(scope);
      await repo.addSubject('Synthetic Subject');
    });
    tearDown(() async {
      await storage.close();
      await repo.close();
      await dir.delete(recursive: true);
    });
    test('existing artifact blocks candidate without receipt', () async {
      f.entries = [graph.item('unknown.txt')];
      expect(await publisher(f.bridge()).inspect(), isNull);
      expect(await storage.readInitialLegacyAttempt(scope), isNull);
      expect(f.creates, 0);
    });
    test(
      'lost response reconciles exact pinned bytes, never replays',
      () async {
        final p = publisher(f.bridge());
        final candidate = (await p.inspect())!;
        expect(f.creates, 0);
        final backup = await SchoolBackupService(repo).export(password);
        f.loseResponse = true;
        final result = await p.publish(
          candidate,
          backup: backup,
          password: password,
        );
        expect(result.status, InitialLegacyStatus.confirmed);
        expect(result.anchor!.digest, candidate.digest);
        expect(f.creates, 1);
        expect(await storage.readBase(scope), isNull);
        expect(await storage.readMigrationJournal(scope), isNull);
        expect(
          (await publisher(f.bridge()).reconcile()).status,
          InitialLegacyStatus.confirmed,
        );
        expect(f.creates, 1);
        expect(await publisher(f.bridge()).inspect(), isNull);
      },
    );
    test(
      'competing unknown artifact after durable receipt stays blocked',
      () async {
        final p = publisher(f.bridge());
        final candidate = (await p.inspect())!;
        final backup = await SchoolBackupService(repo).export(password);
        f.competing = () => f.entries = [graph.item('unknown.txt')];
        final result = await p.publish(
          candidate,
          backup: backup,
          password: password,
        );
        expect(result.status, InitialLegacyStatus.blocked);
        expect(await storage.readInitialLegacyAttempt(scope), isNotNull);
        expect(f.entries.single['name'], 'unknown.txt');
        expect(f.creates, 1);
        f.entries.clear();
        expect(await publisher(f.bridge()).inspect(), isNull);
        expect(f.creates, 1);
      },
    );
  });
}
