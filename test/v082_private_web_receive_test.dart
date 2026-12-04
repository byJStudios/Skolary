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
  var version = 0, requests = 0;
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
    beforeRequest = null;
    item = 'item';
    active = true;
    allowed = true;
    client = MockClient((req) async {
      requests++;
      await beforeRequest?.call();
      expect(req.method, 'GET');
      expect(req.followRedirects, isFalse);
      if (req.url.host == 'graph.microsoft.com') {
        expect(req.headers['authorization'], 'Bearer fixture');
        if (req.url.path.endsWith('/approot')) {
          return http.Response('{"id":"root"}', 200);
        }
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
