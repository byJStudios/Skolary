import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_service.dart';
import 'package:schul_manager_2/data/sync/private_web_sync_baseline.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';

const user = MicrosoftUser(
  tenantId: 'receive-fixture',
  id: 'student',
  email: 'fixture@example.invalid',
  displayName: 'Fixture',
);
Future<JStudiosV080Snapshot> snap(JStudiosSchoolRepository r) async =>
    JStudiosV080Snapshot(tables: await r.exportSyncTables());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late JStudiosSchoolRepository local, remote;
  late SqliteSyncStorage store;
  late MockClient client;
  late PrivateWebReceiveService service;
  String? body;
  var version = 0, requests = 0, puts = 0, posts = 0;
  bool loseResponse = false, rejectCommit = false, fence = false;
  bool rejectSession = false, pauseAfterSession = false;
  String? sessionEtag;
  bool createOnly = false;
  late String item;
  late bool active, allowed;
  Future<void> Function()? beforeRequest;
  Future<void> publish() async {
    body = JStudiosV080CloudDocument(
      tenantId: user.tenantId,
      userId: user.id,
      writer: 'synthetic native',
      writtenAt: DateTime.utc(2026, 1, 1),
      snapshot: await snap(remote),
    ).toJson();
    version++;
  }

  Future<PrivateWebReceiveResult> run() => service.run(
    user: user,
    repository: local,
    storage: store,
    tokenProvider: () async => 'fixture',
    sessionActive: () => active,
    mayImport: () => allowed,
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('skolary-receive-');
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
    final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(local.accountScope)!
        .group(1)!;
    store = await SqliteSyncStorage.open(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: path.join(root.path, 'skolary_sync_probe_v1_$scope.sqlite'),
    );
    body = null;
    version = 0;
    requests = 0;
    puts = 0;
    posts = 0;
    loseResponse = false;
    rejectCommit = false;
    rejectSession = false;
    pauseAfterSession = false;
    fence = false;
    sessionEtag = null;
    createOnly = false;
    beforeRequest = null;
    item = 'item';
    active = true;
    allowed = true;
    client = MockClient((req) async {
      requests++;
      await beforeRequest?.call();
      expect(req.followRedirects, isFalse);
      if (req.url.host == 'graph.microsoft.com') {
        expect(req.headers['authorization'], 'Bearer fixture');
        if (req.url.path.endsWith('/approot')) {
          return http.Response('{"id":"root"}', 200);
        }
        if (req.url.path.contains('skolary-migration')) {
          expect(req.method, 'GET');
          return http.Response('', fence ? 200 : 404);
        }
        if (req.method == 'POST') {
          posts++;
          expect(service.enableWrites, isTrue);
          expect(await store.readPendingWrite(store.scope), isNotNull);
          expect(req.url.path, endsWith('/createUploadSession'));
          createOnly = body == null;
          sessionEtag = req.headers['if-match'];
          if (!createOnly) {
            expect(sessionEtag, '"v$version"');
            expect(req.url.path, contains('/items/$item/'));
          } else {
            expect(sessionEtag, isNull);
            expect(req.url.path, contains('school-records-v080-v1.json'));
          }
          final json = jsonDecode(req.body) as Map;
          expect(
            json['item']['@microsoft.graph.conflictBehavior'],
            createOnly ? 'fail' : 'replace',
          );
          if (rejectSession) return http.Response('', 412);
          if (pauseAfterSession) allowed = false;
          return http.Response(
            '{"uploadUrl":"https://fixture.files.1drv.com/upload"}',
            200,
          );
        }
        expect(req.method, 'GET');
        expect(req.url.path, contains('school-records-v080-v1.json'));
        if (body == null) return http.Response('', 404);
        final etag = '"v$version"';
        if (req.headers['if-none-match'] == etag) return http.Response('', 304);
        return http.Response(
          jsonEncode({
            'id': item,
            'eTag': etag,
            'size': utf8.encode(body!).length,
            '@microsoft.graph.downloadUrl':
                'https://fixture.files.1drv.com/signed',
          }),
          200,
        );
      }
      expect(req.url.host, 'fixture.files.1drv.com');
      expect(req.headers.containsKey('authorization'), isFalse);
      if (req.method == 'PUT') {
        puts++;
        expect(service.enableWrites, isTrue);
        expect(await store.readPendingWrite(store.scope), isNotNull);
        expect(req.url.path, '/upload');
        if (rejectCommit ||
            (createOnly ? body != null : sessionEtag != '"v$version"')) {
          return http.Response('', 412);
        }
        body = req.body;
        version++;
        if (loseResponse) return http.Response('', 503);
        return http.Response('{}', 200);
      }
      expect(req.method, 'GET');
      return http.Response(body!, 200);
    });
    service = PrivateWebReceiveService(client: client);
  });
  tearDown(() async {
    service.dispose();
    client.close();
    await store.close();
    await local.close();
    await remote.close();
    await root.delete(recursive: true);
  });
  test('empty client automatically receives existing native snapshot and persists base', () async {
    await remote.addSubject('Native A');
    await publish();
    final result = await run();
    expect(result.status, PrivateWebReceiveStatus.received);
    expect(result.imported, isTrue);
    expect((await snap(local)).fingerprint, (await snap(remote)).fingerprint);
    expect(
      PrivateWebSyncBaseline.decode(
        (await store.readBase(store.scope))!,
        user,
      ).document.snapshot.fingerprint,
      (await snap(remote)).fingerprint,
    );
    expect((await run()).status, PrivateWebReceiveStatus.current);
  });
  test('native remote change received only while local matches base', () async {
    final id = await remote.addSubject('A');
    await publish();
    await run();
    await remote.updateSubject(id, name: 'Native B', category: 'regular');
    await publish();
    expect((await run()).status, PrivateWebReceiveStatus.received);
    expect((await local.subjects()).single.name, 'Native B');
    await local.updateSubject(id, name: 'Browser C', category: 'regular');
    expect((await run()).status, PrivateWebReceiveStatus.localPending);
    await remote.updateSubject(id, name: 'Native D', category: 'regular');
    await publish();
    expect((await run()).status, PrivateWebReceiveStatus.conflict);
    expect((await local.subjects()).single.name, 'Browser C');
  });
  test(
    'nonempty first-use local data without common base is not replaced',
    () async {
      await local.addSubject('Local');
      await remote.addSubject('Remote');
      await publish();
      expect((await run()).status, PrivateWebReceiveStatus.conflict);
      expect((await local.subjects()).single.name, 'Local');
      expect(await store.readBase(store.scope), isNull);
    },
  );
  test('matching imported snapshots automatically establish base', () async {
    await remote.addSubject('Same');
    await publish();
    await local.importSyncTables(
      (await snap(remote)).tables,
      expectedLocalFingerprint: (await snap(local)).fingerprint,
    );
    final result = await run();
    expect(result.status, PrivateWebReceiveStatus.current);
    expect(result.imported, isFalse);
    expect(await store.readBase(store.scope), isNotNull);
  });
  test(
    'foreground editing gate pauses import without baseline advancement',
    () async {
      await remote.addSubject('A');
      await publish();
      allowed = false;
      expect((await run()).status, PrivateWebReceiveStatus.paused);
      expect((await local.subjects()).isEmpty, isTrue);
      expect(await store.readBase(store.scope), isNull);
      allowed = true;
      expect((await run()).status, PrivateWebReceiveStatus.received);
    },
  );
  test('pending intent and invalid base fail closed before network', () async {
    await store.preparePendingWrite(store.scope, utf8.encode('pending'));
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    expect(requests, 0);
    await store.clearPendingWrite(store.scope, 'pending');
    await store.prepareInitialBase(store.scope, utf8.encode('invalid'));
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    expect(requests, 0);
  });
  test(
    'missing or replaced established file never overwrites local data',
    () async {
      await remote.addSubject('A');
      await publish();
      await run();
      final old = body;
      body = null;
      expect((await run()).status, PrivateWebReceiveStatus.conflict);
      body = old;
      item = 'replacement';
      expect((await run()).status, PrivateWebReceiveStatus.conflict);
      expect((await local.subjects()).single.name, 'A');
    },
  );
  test('closed session stops before network and import', () async {
    active = false;
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    expect(requests, 0);
  });
  void enableWriter() {
    service.dispose();
    service = PrivateWebReceiveService(client: client, enableWrites: true);
  }

  test(
    'writer creates initial snapshot, then updates a verified existing file',
    () async {
      enableWriter();
      await local.addSubject('Local');
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(puts, 1);
      expect(await store.readPendingWrite(store.scope), isNull);
      final first = PrivateWebSyncBaseline.decode(
        (await store.readBase(store.scope))!,
        user,
      );
      expect(
        first.document.snapshot.fingerprint,
        (await snap(local)).fingerprint,
      );
      final id = (await local.subjects()).single.id;
      await local.updateSubject(id, name: 'Local B', category: 'regular');
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(puts, 2);
      expect(posts, 2);
      expect(await store.readPendingWrite(store.scope), isNull);
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(puts, 2);
    },
  );

  test(
    'writer merges independent existing rows and refuses a same-row conflict',
    () async {
      enableWriter();
      final a = await remote.addSubject('A');
      final b = await remote.addSubject('B');
      await publish();
      expect((await run()).status, PrivateWebReceiveStatus.received);
      await local.updateSubject(a, name: 'Local A', category: 'regular');
      await remote.updateSubject(b, name: 'Native B', category: 'regular');
      await publish();
      expect((await run()).status, PrivateWebReceiveStatus.received);
      expect(puts, 1);
      expect(
        (await local.subjects()).map((x) => x.name),
        unorderedEquals(['Local A', 'Native B']),
      );
      expect(await store.readPendingWrite(store.scope), isNull);
      await remote.importSyncTables(
        (await snap(local)).tables,
        expectedLocalFingerprint: (await snap(remote)).fingerprint,
      );
      await local.updateSubject(a, name: 'Local C', category: 'regular');
      await remote.updateSubject(a, name: 'Native C', category: 'regular');
      await publish();
      expect((await run()).status, PrivateWebReceiveStatus.conflict);
      expect(puts, 1);
      expect((await local.subjects()).map((x) => x.name), contains('Local C'));
    },
  );

  test('lost response retains durable intent and recovers exact bytes without replay', () async {
    enableWriter();
    await local.addSubject('Local');
    loseResponse = true;
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    expect(puts, 1);
    expect(await store.readPendingWrite(store.scope), isNotNull);
    expect(await store.readBase(store.scope), isNull);
    final scope = store.scope;
    final intent = await store.readPendingWrite(scope);
    await store.close();
    store = await SqliteSyncStorage.open(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: path.join(root.path, 'skolary_sync_probe_v1_$scope.sqlite'),
    );
    expect(await store.readPendingWrite(scope), intent);
    service.dispose();
    service = PrivateWebReceiveService(client: client, enableWrites: true);
    expect((await run()).status, PrivateWebReceiveStatus.current);
    expect(puts, 1);
    expect(posts, 1);
    expect(await store.readPendingWrite(store.scope), isNull);
    expect(await store.readBase(store.scope), isNotNull);
  });

  test(
    'failed session creation clears only its proven unsent intent',
    () async {
      enableWriter();
      await local.addSubject('Local');
      rejectSession = true;
      expect((await run()).status, PrivateWebReceiveStatus.blocked);
      expect(posts, 1);
      expect(puts, 0);
      expect(await store.readPendingWrite(store.scope), isNull);
      expect(await store.readBase(store.scope), isNull);
      rejectSession = false;
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(posts, 2);
      expect(puts, 1);
    },
  );

  test(
    'closing import gate after session creation never sends payload',
    () async {
      enableWriter();
      await local.addSubject('Local');
      pauseAfterSession = true;
      expect((await run()).status, PrivateWebReceiveStatus.blocked);
      expect(posts, 1);
      expect(puts, 0);
      expect(await store.readPendingWrite(store.scope), isNull);
      expect(await store.readBase(store.scope), isNull);
      allowed = true;
      pauseAfterSession = false;
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(puts, 1);
    },
  );

  test('remote changes after local merge keep the recovery journal', () async {
    enableWriter();
    final a = await remote.addSubject('A');
    final b = await remote.addSubject('B');
    await publish();
    expect((await run()).status, PrivateWebReceiveStatus.received);
    final oldBase = await store.readBase(store.scope);
    await local.updateSubject(a, name: 'Local A', category: 'regular');
    await remote.updateSubject(b, name: 'Native B', category: 'regular');
    await publish();
    var changed = false;
    beforeRequest = () async {
      if (puts == 1 &&
          !changed &&
          (await local.subjects()).any((x) => x.name == 'Native B')) {
        changed = true;
        await remote.updateSubject(
          b,
          name: 'Native newer',
          category: 'regular',
        );
        await publish();
      }
    };
    expect((await run()).status, PrivateWebReceiveStatus.conflict);
    expect(changed, isTrue);
    expect(puts, 1);
    expect(await store.readBase(store.scope), oldBase);
    expect(await store.readPendingWrite(store.scope), isNotNull);
    expect(
      (await local.subjects()).map((x) => x.name),
      unorderedEquals(['Local A', 'Native B']),
    );
  });

  test('failed commit retains intent without automatic replay or baseline advancement', () async {
    enableWriter();
    await local.addSubject('Local');
    rejectCommit = true;
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    final intent = await store.readPendingWrite(store.scope);
    expect(intent, isNotNull);
    rejectCommit = false;
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    expect(puts, 1);
    expect(posts, 1);
    expect(await store.readPendingWrite(store.scope), intent);
    expect(await store.readBase(store.scope), isNull);
  });

  test(
    'writer refuses a revision fence and does not create a pending intent',
    () async {
      enableWriter();
      await local.addSubject('Local');
      fence = true;
      expect((await run()).status, PrivateWebReceiveStatus.blocked);
      expect(puts, 0);
      expect(posts, 0);
      expect(await store.readPendingWrite(store.scope), isNull);
    },
  );

  test('newer local edits after uncertain upload are preserved', () async {
    enableWriter();
    final id = await local.addSubject('Local');
    loseResponse = true;
    expect((await run()).status, PrivateWebReceiveStatus.blocked);
    await local.updateSubject(id, name: 'Newer local', category: 'regular');
    expect((await run()).status, PrivateWebReceiveStatus.localPending);
    expect(puts, 1);
    expect((await local.subjects()).single.name, 'Newer local');
    expect(await store.readPendingWrite(store.scope), isNull);
    loseResponse = false;
    expect((await run()).status, PrivateWebReceiveStatus.current);
    expect(puts, 2);
    expect((await local.subjects()).single.name, 'Newer local');
  });

  test('regular uploads do not exhaust the immutable backup quota', () async {
    enableWriter();
    final id = await local.addSubject('First');
    expect((await run()).status, PrivateWebReceiveStatus.current);
    final existing = await store.writeBackup(
      store.scope,
      'manual',
      utf8.encode('keep me'),
    );
    for (var i = 0; i < SqliteSyncStorage.maxBackups + 2; i++) {
      final old = body;
      await local.updateSubject(id, name: 'Change $i', category: 'regular');
      expect((await run()).status, PrivateWebReceiveStatus.current);
      final saved = await store.readBrowserWriteRecovery(store.scope);
      expect(saved.cloud, old);
      expect(saved.local, isNotNull);
    }
    expect(await store.readBackup(store.scope, existing), 'keep me');
    expect(puts, SqliteSyncStorage.maxBackups + 3);
  });

  test(
    'repeated receives work even with full immutable backup quota',
    () async {
      final id = await remote.addSubject('Native');
      await publish();
      expect((await run()).status, PrivateWebReceiveStatus.received);
      final existing = await store.writeBackup(
        store.scope,
        'manual',
        utf8.encode('keep'),
      );
      for (var i = 1; i < SqliteSyncStorage.maxBackups; i++) {
        await store.writeBackup(store.scope, 'manual', utf8.encode('keep $i'));
      }
      for (var i = 0; i < SqliteSyncStorage.maxBackups + 2; i++) {
        final previous = await store.readBase(store.scope);
        await remote.updateSubject(id, name: 'Native $i', category: 'regular');
        await publish();
        expect((await run()).status, PrivateWebReceiveStatus.received);
        expect(await store.readBrowserReceiveRecovery(store.scope), previous);
        expect(
          (await snap(local)).fingerprint,
          (await snap(remote)).fingerprint,
        );
      }
      expect(await store.readBackup(store.scope, existing), 'keep');
      expect(puts, 0);
      expect(posts, 0);
    },
  );

  test(
    'receive interrupted after import retains ancestor until confirmation',
    () async {
      final id = await remote.addSubject('Native');
      await publish();
      expect((await run()).status, PrivateWebReceiveStatus.received);
      final old = await store.readBase(store.scope);
      await remote.updateSubject(id, name: 'Native next', category: 'regular');
      await publish();
      await local.importSyncTables(
        (await snap(remote)).tables,
        expectedLocalFingerprint: (await snap(local)).fingerprint,
      );
      // Simulate process loss after SQLite import but before baseline commit.
      expect(await store.readBase(store.scope), old);
      expect(await store.readBrowserReceiveRecovery(store.scope), isNull);
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(await store.readBrowserReceiveRecovery(store.scope), old);
      expect(await store.readBase(store.scope), isNot(old));
      expect((await run()).status, PrivateWebReceiveStatus.current);
      expect(await store.readBrowserReceiveRecovery(store.scope), old);
    },
  );

  test('missing cloud never causes upload', () async {
    expect((await run()).status, PrivateWebReceiveStatus.noCloud);
    await local.addSubject('Local');
    expect((await run()).status, PrivateWebReceiveStatus.localPending);
    expect(await store.readBase(store.scope), isNull);
  });
  test('empty cloud cannot automatically delete existing data', () async {
    await remote.addSubject('A');
    await publish();
    await run();
    final empty = JStudiosV080Snapshot(
      tables: {
        for (final table in JStudiosSchoolRepository.syncTables) table: [],
      },
    );
    await remote.importSyncTables(
      empty.tables,
      expectedLocalFingerprint: (await snap(remote)).fingerprint,
    );
    await publish();
    expect((await run()).status, PrivateWebReceiveStatus.conflict);
    expect((await local.subjects()).single.name, 'A');
  });
  test(
    'local edit during cloud read preserves the newer local record',
    () async {
      await remote.addSubject('Native');
      await publish();
      beforeRequest = () async {
        beforeRequest = null;
        await local.addSubject('New local edit');
      };
      final result = await run();
      expect(result.status, PrivateWebReceiveStatus.conflict);
      expect((await local.subjects()).single.name, 'New local edit');
      expect(await store.readBase(store.scope), isNull);
    },
  );
  test(
    'repository cancels receive transaction when UI gate closes before commit',
    () async {
      await remote.addSubject('Native');
      final proposed = await snap(remote);
      final original = await snap(local);
      var calls = 0;
      await expectLater(
        local.importSyncTables(
          proposed.tables,
          expectedLocalFingerprint: original.fingerprint,
          mayImport: () => ++calls == 1,
        ),
        throwsStateError,
      );
      expect((await snap(local)).fingerprint, original.fingerprint);
      expect(calls, 2);
    },
  );
}
