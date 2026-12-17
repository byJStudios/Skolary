import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_sync.dart';
import 'package:schul_manager_2/features/excuses/signature_vault_codec.dart';

import 'v082_signature_vault_codec_test.dart' show fixturePng;

const identity = MicrosoftUser(
  id: 'synthetic-user',
  tenantId: 'synthetic-tenant',
  email: 'fixture@example.invalid',
  displayName: 'Fixture',
);
const account = 'synthetic-tenant_synthetic-user';
const nonce = '1234567890abcdef1234567890abcdef';
const probeName = 'skolary-signatures-v3-probe-$nonce.json';

class GraphFixture {
  GraphFixture({this.name = SignatureV3Document.filename});
  final String name;
  String? raw;
  int version = 0, writes = 0, deletes = 0, requests = 0;
  bool active = true, ignoreEtag = false;
  String user = identity.id, root = 'root', drive = 'drive';
  bool loseWriteReply = false;
  void Function()? competing;
  String get etag => '"$version"';
  String get named => '/v1.0/me/drive/items/$root:/$name';
  http.Response json(Object v, [int status = 200]) =>
      http.Response(jsonEncode(v), status);
  Map<String, Object> get metadata => {
    'name': name,
    'id': 'file',
    'eTag': etag,
    'size': utf8.encode(raw!).length,
    'parentReference': {'id': root, 'driveId': drive},
    'file': <String, dynamic>{},
    '@microsoft.graph.downloadUrl': 'https://fixture.files.1drv.com/synthetic',
  };
  late final client = MockClient((request) async {
    requests++;
    expect(request.followRedirects, isFalse);
    if (request.url.host == 'graph.microsoft.com') {
      expect(request.headers['authorization'], 'Bearer synthetic-only');
      final path = request.url.path;
      if (path == '/v1.0/me') return json({'id': user});
      if (path == '/v1.0/me/drive/special/approot') {
        return json({
          'id': root,
          'parentReference': {'driveId': drive},
          'folder': {'childCount': raw == null ? 0 : 1},
        });
      }
      if (path == '/v1.0/me/drive/items/$root/children') {
        return json({
          'value': raw == null ? [] : [metadata],
        });
      }
      if (path == named && request.method == 'GET') {
        return raw == null ? http.Response('', 404) : json(metadata);
      }
      if (path == '$named:/createUploadSession' && request.method == 'POST') {
        expect(
          jsonDecode(request.body)['item']['@microsoft.graph.conflictBehavior'],
          'fail',
        );
        return json({'uploadUrl': 'https://fixture.up.1drv.com/synthetic'});
      }
      if (path == '/v1.0/me/drive/items/file/content' &&
          request.method == 'PUT') {
        competing?.call();
        if (raw == null) return http.Response('', 404);
        expect(request.headers['if-match'], isNotNull);
        if (!ignoreEtag && request.headers['if-match'] != etag) {
          return http.Response('', 412);
        }
        raw = utf8.decode(request.bodyBytes);
        version++;
        writes++;
        if (loseWriteReply) {
          loseWriteReply = false;
          throw http.ClientException('synthetic lost reply');
        }
        return json(metadata);
      }
      if (path == '/v1.0/me/drive/items/file' && request.method == 'DELETE') {
        if (request.headers['if-match'] != etag) return http.Response('', 412);
        raw = null;
        deletes++;
        return http.Response('', 204);
      }
      throw StateError('Unexpected fixture Graph request');
    }
    expect(request.headers.containsKey('authorization'), isFalse);
    if (request.url.host == 'fixture.up.1drv.com' && request.method == 'PUT') {
      if (raw != null) return http.Response('', 409);
      raw = utf8.decode(request.bodyBytes);
      writes++;
      version++;
      return json(metadata, 201);
    }
    if (request.url.host == 'fixture.files.1drv.com' &&
        request.method == 'GET') {
      return http.Response.bytes(utf8.encode(raw!), 200);
    }
    throw StateError('Unexpected fixture signed request');
  });

  SignatureV3GraphTransport transport({bool verified = true}) =>
      SignatureV3GraphTransport(
        identity: identity,
        client: client,
        tokenProvider: () async => 'synthetic-only',
        active: () => active,
        conditionalWritesVerified: verified,
      );
  SignatureV3GraphCapabilityProbe probe() => SignatureV3GraphCapabilityProbe(
    identity: identity,
    client: client,
    tokenProvider: () async => 'synthetic-only',
    active: () => active,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String first, second, third;
  setUpAll(() async {
    first = SignatureV3Document(
      SignatureVaultSnapshot.fromBytes(account, {'A': await fixturePng(40)}),
    ).encode();
    second = SignatureV3Document(
      SignatureVaultSnapshot.fromBytes(account, {'A': await fixturePng(80)}),
    ).encode();
    third = SignatureV3Document(SignatureVaultSnapshot.fromBytes(account, {}))
        .encode();
  });
  test(
    'write gate is closed until real provider capability is verified',
    () async {
      final f = GraphFixture();
      await expectLater(
        f.transport(verified: false).commit(null, first),
        throwsStateError,
      );
      expect(f.requests, 0);
    },
  );
  test('create, exact version replace, and stale preflight', () async {
    final f = GraphFixture(), t = f.transport();
    expect(await t.read(), isNull);
    final one = await t.commit(null, first);
    expect(one.raw, first);
    final two = await t.commit(one, second);
    expect(two.raw, second);
    expect(two.version, isNot(one.version));
    await expectLater(t.commit(one, third), throwsStateError);
    expect(f.raw, second);
    expect(f.writes, 2);
  });
  test('provider rejects race after preflight; no optimistic result', () async {
    final f = GraphFixture(), t = f.transport();
    final one = await t.commit(null, first);
    f.competing = () {
      f.competing = null;
      f.raw = third;
      f.version++;
    };
    await expectLater(t.commit(one, second), throwsStateError);
    expect(f.raw, third);
    expect(f.writes, 1);
  });
  test(
    'lost reply is not reported as success; subsequent read recovers bytes',
    () async {
      final f = GraphFixture(), t = f.transport();
      final one = await t.commit(null, first);
      f.loseWriteReply = true;
      await expectLater(
        t.commit(one, second),
        throwsA(isA<http.ClientException>()),
      );
      expect((await t.read())!.raw, second);
    },
  );
  test('foreign Graph identity never reaches a write', () async {
    final f = GraphFixture()..user = 'wrong';
    await expectLater(f.transport().commit(null, first), throwsStateError);
    expect(f.writes, 0);
  });
  test(
    'synthetic capability probe confirms stale and parallel compare-and-swap',
    () async {
      final f = GraphFixture(name: probeName);
      final p = f.probe();
      final result = await p.run(nonce: nonce);
      expect(result.staleRejected, isTrue);
      expect(result.raceRejected, isTrue);
      expect(result.cleaned, isTrue);
      expect(f.raw, isNull);
      expect(f.deletes, 1);
    },
  );
  test(
    'probe detects a provider ignoring If-Match, even when uploads succeed',
    () async {
      final f = GraphFixture(name: probeName)..ignoreEtag = true;
      final result = await f.probe().run(nonce: nonce);
      expect(result.staleRejected, isFalse);
      expect(result.raceRejected, isFalse);
      expect(result.cleaned, isTrue);
      expect(f.raw, isNull);
    },
  );
  test('probe refuses existing and non-synthetic names', () async {
    final f = GraphFixture(name: probeName)..raw = 'existing';
    await expectLater(f.probe().run(nonce: nonce), throwsStateError);
    expect(f.writes, 0);
    expect(f.deletes, 0);
    final before = f.requests;
    await expectLater(
      f.probe().run(nonce: SignatureV3Document.filename),
      throwsArgumentError,
    );
    expect(f.requests, before);
  });
}
