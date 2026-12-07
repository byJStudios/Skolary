import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/sync/graph_client.dart';
import 'package:schul_manager_2/data/sync/sync_service.dart';
import 'package:schul_manager_2/data/sync/tenant_safe_sync_probe.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';

const nonce = 'a1234567890abcdef1234567890abcde';
final name = JStudiosV080GraphAppRoot.probeFileName(nonce);
final identity = JStudiosV080SyncService.tenantProbeIdentity(nonce);

class TenantFixtureCloud {
  String? content;
  int version = 0;
  int writes = 0;
  int requests = 0;
  String get etag => '"v$version"';
  http.Response response(Object data, [int status = 200]) => http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  late final client = MockClient((req) async {
    requests++;
    expect(req.followRedirects, isFalse);
    if (req.url.host == 'graph.microsoft.com') {
      expect(req.headers['authorization'], 'Bearer bound-fixture');
      expect(req.url.path, isNot(contains(JStudiosV080GraphAppRoot.fileName)));
      if (req.url.path.endsWith('/approot')) return response({'id': 'root'});
      if (req.method == 'POST') {
        if (content == null) {
          expect(
            req.url.path,
            endsWith('/items/root:/$name:/createUploadSession'),
          );
        } else {
          expect(req.url.path, endsWith('/items/item/createUploadSession'));
          expect(req.headers['if-match'], etag);
        }
        expect(
          jsonDecode(req.body)['item']['@microsoft.graph.conflictBehavior'],
          content == null ? 'fail' : 'replace',
        );
        return response({'uploadUrl': 'https://fixture.up.1drv.com/signed'});
      }
      expect(req.method, 'GET');
      expect(req.url.path, endsWith('/items/root:/$name'));
      if (content == null) return response({}, 404);
      if (req.headers['if-none-match'] == etag) return http.Response('', 304);
      return response({
        'id': 'item',
        'name': name,
        'eTag': etag,
        'size': utf8.encode(content!).length,
        '@microsoft.graph.downloadUrl': 'https://fixture.files.1drv.com/signed',
      });
    }
    expect(req.headers.containsKey('authorization'), isFalse);
    if (req.url.host == 'fixture.up.1drv.com') {
      expect(req.method, 'PUT');
      final next = utf8.decode(req.bodyBytes);
      JStudiosV080CloudDocument.parse(
        next,
        identity.tenantId,
        identity.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      content = next;
      version++;
      writes++;
      return response({'id': 'item'}, 201);
    }
    expect(req.url.host, 'fixture.files.1drv.com');
    expect(req.method, 'GET');
    return http.Response(content!, 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late TenantFixtureCloud cloud;
  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    root = await Directory.systemTemp.createTemp('skolary-tenant-safe-sync-');
    cloud = TenantFixtureCloud();
  });
  tearDown(() async {
    cloud.client.close();
    await root.delete(recursive: true);
  });
  TenantSafeSyncProbe runner() => TenantSafeSyncProbe(
    client: cloud.client,
    factory: ffi.databaseFactoryFfi,
    testRoot: root.path,
  );
  test('complete tenant probe writes only five synthetic versions and preserves conflict', () async {
    final result = await runner().run(
      nonce: nonce,
      tokenProvider: () async => 'bound-fixture',
    );
    expect(result, name);
    expect(cloud.writes, 5);
    final finalCloud = JStudiosV080CloudDocument.parse(
      cloud.content!,
      identity.tenantId,
      identity.id,
      JStudiosSchoolRepository.syncTables.toSet(),
    );
    expect(
      finalCloud.snapshot.tables['subjects']!.map((r) => r['name']).toSet(),
      {'Cloud conflict A', 'Cloud B second'},
    );
    final local = await JStudiosSchoolRepository.open(
      tenantId: identity.tenantId,
      userId: identity.id,
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfi,
    );
    try {
      expect((await local.subjects()).map((s) => s.name).toSet(), {
        'Local conflict A',
        'Cloud B second',
      });
    } finally {
      await local.close();
    }
  });
  test(
    'new browser writer probe roundtrip, restart recovery and conflicts',
    () async {
      final result = await runner().runBrowserWriter(
        nonce: nonce,
        tokenProvider: () async => 'bound-fixture',
        active: () => true,
      );
      expect(result, name);
      expect(cloud.writes, 6);
      final finalCloud = JStudiosV080CloudDocument.parse(
        cloud.content!,
        identity.tenantId,
        identity.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      expect(
        finalCloud.snapshot.tables['subjects']!.map((r) => r['name']).toSet(),
        {'Cloud conflict A', 'Cloud B second'},
      );
    },
  );
  test(
    'browser writer probe refuses occupied namespace and inactive session',
    () async {
      cloud.content = '{"existing":true}';
      await expectLater(
        runner().runBrowserWriter(
          nonce: nonce,
          tokenProvider: () async => 'bound-fixture',
          active: () => true,
        ),
        throwsA(
          isA<TenantSafeSyncProbeException>().having(
            (e) => e.phase,
            'phase',
            'browser-writer-fresh-cloud',
          ),
        ),
      );
      expect(cloud.writes, 0);
      expect(cloud.content, '{"existing":true}');
      final requests = cloud.requests;
      await expectLater(
        runner().runBrowserWriter(
          nonce: nonce,
          tokenProvider: () async =>
              throw StateError('Unexpected token request'),
          active: () => false,
        ),
        throwsA(isA<TenantSafeSyncProbeException>()),
      );
      expect(cloud.requests, requests);
    },
  );

  test('existing synthetic namespace refuses all writes', () async {
    cloud.content = '{"existing":true}';
    await expectLater(
      runner().run(nonce: nonce, tokenProvider: () async => 'bound-fixture'),
      throwsA(
        isA<TenantSafeSyncProbeException>().having(
          (e) => e.phase,
          'phase',
          'fresh-cloud-namespace',
        ),
      ),
    );
    expect(cloud.writes, 0);
    expect(cloud.content, '{"existing":true}');
  });
  test('invalid nonce rejected before token or HTTP access', () async {
    var tokenCalls = 0;
    await expectLater(
      runner().run(
        nonce: 'school-records-v080-v1',
        tokenProvider: () async {
          tokenCalls++;
          return 'bound-fixture';
        },
      ),
      throwsArgumentError,
    );
    expect(tokenCalls, 0);
    expect(cloud.requests, 0);
  });
  test(
    'tenant transport refuses unconfirmed root and arbitrary item ID',
    () async {
      final graph = JStudiosV080GraphAppRoot.tenantProbe(
        nonce: nonce,
        client: cloud.client,
      );
      try {
        await expectLater(
          graph.upload(
            token: 'bound-fixture',
            rootId: 'root',
            previous: null,
            json: '{}',
          ),
          throwsA(isA<JStudiosV080GraphException>()),
        );
        expect(cloud.requests, 0);
        final read = await graph.read('bound-fixture');
        final before = cloud.requests;
        await expectLater(
          graph.upload(
            token: 'bound-fixture',
            rootId: 'foreign',
            previous: null,
            json: '{}',
          ),
          throwsA(isA<JStudiosV080GraphException>()),
        );
        await expectLater(
          graph.upload(
            token: 'bound-fixture',
            rootId: read.rootId,
            previous: const JStudiosV080GraphFile(
              id: 'foreign-item',
              etag: 'v',
              content: '{}',
            ),
            json: '{}',
          ),
          throwsA(isA<JStudiosV080GraphException>()),
        );
        expect(cloud.requests, before);
        expect(cloud.writes, 0);
      } finally {
        graph.dispose();
      }
    },
  );
  test(
    'real-tenant recovery probe completes one synthetic write with no replay',
    () async {
      final result = await runner().runRecovery(
        nonce: nonce,
        tokenProvider: () async => 'bound-fixture',
      );
      expect(result, name);
      expect(cloud.writes, 1);
      expect(cloud.version, 1);
      final finalCloud = JStudiosV080CloudDocument.parse(
        cloud.content!,
        identity.tenantId,
        identity.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      expect(
        finalCloud.snapshot.tables['subjects']!.single['name'],
        'Synthetic recovery',
      );
    },
  );
  test('recovery probe refuses an existing cloud namespace', () async {
    cloud.content = '{"existing":true}';
    await expectLater(
      runner().runRecovery(
        nonce: nonce,
        tokenProvider: () async => 'bound-fixture',
      ),
      throwsA(
        isA<TenantSafeSyncProbeException>().having(
          (e) => e.phase,
          'phase',
          'recovery-fresh-cloud',
        ),
      ),
    );
    expect(cloud.writes, 0);
    expect(cloud.content, '{"existing":true}');
  });
}
