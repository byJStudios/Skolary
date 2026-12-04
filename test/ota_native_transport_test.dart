import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_native_transport.dart';

import 'ota_gate_test.dart' show MemoryStore;
import 'ota_manifest_test.dart' as fixture;

class Client extends http.BaseClient {
  Client(this.handle);
  final Future<http.StreamedResponse> Function(http.BaseRequest) handle;
  bool closed = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handle(request);
  @override
  void close() {
    closed = true;
  }
}

http.StreamedResponse response(
  List<int> bytes, {
  int status = 200,
  Map<String, String>? headers,
  int? length,
}) => http.StreamedResponse(
  Stream.value(bytes),
  status,
  headers: headers ?? {'content-type': 'application/json'},
  contentLength: length ?? bytes.length,
);

void main() {
  late KeyPair key;
  late OtaTrust trust;
  late MemoryStore store;
  late String catalog;
  late Directory root;
  setUpAll(() async {
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final publicKey = await key.extractPublicKey() as SimplePublicKey;
    trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: fixture.origin,
      webOrigin: fixture.webOrigin,
      keys: {'fixture': publicKey.bytes},
    );
    catalog = await fixture.sign(fixture.payload(), key);
  });
  setUp(() async {
    store = MemoryStore();
    root = await Directory.systemTemp.createTemp('ota-transfer-test-');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  OtaNativeTransport transport(
    Client c, {
    Duration idle = const Duration(seconds: 2),
  }) => OtaNativeTransport(
    OtaGate(trust, store),
    clientFactory: () => c,
    idleTimeout: idle,
  );
  Future<OtaDecision> check(OtaNativeTransport t) => t.check(
    now: fixture.now,
    platform: OtaPlatform.android,
    architecture: OtaArchitecture.arm64,
    installedBuild: 59,
    installedVersion: '0.8.2',
  );
  Future<OtaDecision> offer() => OtaGate(trust, store).evaluate(
    catalog,
    now: fixture.now,
    platform: OtaPlatform.android,
    architecture: OtaArchitecture.arm64,
    installedBuild: 59,
    installedVersion: '0.8.2',
  );
  Matcher failure(OtaTransferFailure value) =>
      isA<OtaTransferException>().having((e) => e.failure, 'failure', value);

  test(
    'fixed channel URL, no credentials or redirects, authenticated offer',
    () async {
      final c = Client((r) async {
        expect(
          r.url.toString(),
          '${fixture.origin}/channels/pilot/manifest.json',
        );
        expect(r.method, 'GET');
        expect(r.followRedirects, isFalse);
        expect(r.headers['authorization'], isNull);
        expect(r.headers['cookie'], isNull);
        expect(r.headers['accept-encoding'], 'identity');
        return response(utf8.encode(catalog));
      });
      expect((await check(transport(c))).status, OtaStatus.available);
      expect(c.closed, isTrue);
      expect(store.writes, 1);
    },
  );
  test(
    'redirects and partial or unavailable responses never advance watermark',
    () async {
      for (final status in [302, 206, 404, 503]) {
        final c = Client(
          (_) async => response(
            [],
            status: status,
            headers: {'location': 'https://other.invalid/'},
          ),
        );
        await expectLater(
          check(transport(c)),
          throwsA(failure(OtaTransferFailure.httpStatus)),
        );
        expect(c.closed, isTrue);
      }
      expect(store.writes, 0);
    },
  );
  test('invalid content type, compression, range and oversize fail', () async {
    for (final headers in [
      {'content-type': 'text/html'},
      {'content-type': 'application/json', 'content-encoding': 'gzip'},
      {'content-type': 'application/json', 'content-range': 'bytes 0-5/100'},
    ]) {
      final c = Client(
        (_) async => response(utf8.encode(catalog), headers: headers),
      );
      await expectLater(
        check(transport(c)),
        throwsA(failure(OtaTransferFailure.invalidResponse)),
      );
    }
    final c = Client((_) async => response([], length: 131073));
    await expectLater(
      check(transport(c)),
      throwsA(failure(OtaTransferFailure.invalidResponse)),
    );
    expect(store.writes, 0);
  });
  test('chunked catalog cannot exceed byte limit', () async {
    final c = Client(
      (_) async => http.StreamedResponse(
        Stream.value(List.filled(131073, 65)),
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    await expectLater(
      check(transport(c)),
      throwsA(failure(OtaTransferFailure.invalidResponse)),
    );
    expect(store.writes, 0);
  });
  test('bad signature is not offered', () async {
    final object = jsonDecode(catalog) as Map<String, dynamic>;
    object['signature'] = fixture.b64(List.filled(64, 0));
    final c = Client((_) async => response(utf8.encode(jsonEncode(object))));
    await expectLater(check(transport(c)), throwsFormatException);
    expect(store.writes, 0);
  });
  test(
    'successful staging verifies disk bytes and neutral extension',
    () async {
      final decision = await offer();
      final c = Client((r) async {
        expect(r.url.toString(), decision.artifact!.url);
        expect(r.followRedirects, isFalse);
        return response(
          fixture.content,
          headers: {'content-type': 'application/octet-stream'},
        );
      });
      final progress = <int>[];
      final result = await transport(c).stage(
        decision,
        root,
        progress: (n, total) {
          expect(total, fixture.content.length);
          progress.add(n);
        },
      );
      expect(await result.file.readAsBytes(), fixture.content);
      expect(result.file.path, endsWith('verified.bin'));
      expect(progress.last, fixture.content.length);
      expect(c.closed, isTrue);
      expect(await root.list().length, 1);
      await result.discard();
      expect(await root.list().length, 0);
    },
  );
  test(
    'truncated, altered, oversized and redirected downloads leave no files',
    () async {
      final decision = await offer();
      for (final body in [
        fixture.content.sublist(1),
        [...fixture.content, 0],
        [fixture.content.first ^ 1, ...fixture.content.skip(1)],
      ]) {
        final c = Client(
          (_) async => http.StreamedResponse(Stream.value(body), 200),
        );
        await expectLater(
          transport(c).stage(decision, root),
          throwsA(anything),
        );
        expect(await root.list().length, 0);
        expect(c.closed, isTrue);
      }
      final c = Client(
        (_) async => response(
          [],
          status: 302,
          headers: {'location': 'https://other.invalid/'},
        ),
      );
      await expectLater(
        transport(c).stage(decision, root),
        throwsA(failure(OtaTransferFailure.httpStatus)),
      );
      expect(await root.list().length, 0);
    },
  );
  test('cancelled transfer removes temporary file', () async {
    final decision = await offer();
    var cancelled = false;
    final c = Client(
      (_) async => http.StreamedResponse(
        Stream.fromIterable([
          fixture.content.sublist(0, 3),
          fixture.content.sublist(3),
        ]),
        200,
      ),
    );
    await expectLater(
      transport(c).stage(
        decision,
        root,
        cancelled: () => cancelled,
        progress: (_, _) => cancelled = true,
      ),
      throwsA(failure(OtaTransferFailure.cancelled)),
    );
    expect(await root.list().length, 0);
  });
  test(
    'stale offer rejected before download and after concurrent refresh',
    () async {
      final decision = await offer();
      final newer = await fixture.sign(
        fixture.payload(build: 61, sequence: 2),
        key,
      );
      final gate = OtaGate(trust, store);
      final c = Client((_) async {
        await gate.evaluate(
          newer,
          now: fixture.now,
          platform: OtaPlatform.android,
          architecture: OtaArchitecture.arm64,
          installedBuild: 59,
          installedVersion: '0.8.2',
        );
        return response(
          fixture.content,
          headers: {'content-type': 'application/octet-stream'},
        );
      });
      await expectLater(
        transport(c).stage(decision, root),
        throwsA(failure(OtaTransferFailure.stale)),
      );
      expect(await root.list().length, 0);
      final unused = Client(
        (_) async => throw StateError('Must not contact server'),
      );
      await expectLater(
        transport(unused).stage(decision, root),
        throwsA(failure(OtaTransferFailure.stale)),
      );
      expect(await root.list().length, 0);
    },
  );
  test(
    'idle response timeout closes client and removes partial file',
    () async {
      final decision = await offer();
      final stream = StreamController<List<int>>();
      final c = Client((_) async => http.StreamedResponse(stream.stream, 200));
      try {
        await expectLater(
          transport(
            c,
            idle: const Duration(milliseconds: 30),
          ).stage(decision, root),
          throwsA(failure(OtaTransferFailure.timeout)),
        );
        expect(await root.list().length, 0);
        expect(c.closed, isTrue);
      } finally {
        await stream.close();
      }
    },
  );
}
