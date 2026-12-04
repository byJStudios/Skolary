import 'dart:convert';
import 'dart:io';
import 'dart:ffi' show Abi;

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_native_service.dart';
import 'package:schul_manager_2/core/updates/ota_native_transport.dart';

import 'ota_gate_test.dart' show MemoryStore;
import 'ota_manifest_test.dart' as fixture;
import 'ota_native_transport_test.dart' show Client, response;

void main() {
  const repository = 'byJStudios/Skolary';
  const origin = 'https://github.com';
  late KeyPair key;
  late OtaTrust trust;
  late String catalog;
  late Directory root;
  late MemoryStore store;
  late String pin;
  Map<String, dynamic> githubPayload() {
    final data = fixture.payload();
    for (final a in data['artifacts'] as List) {
      final platform = OtaPlatform.values.byName(a['platform'] as String);
      final architecture = OtaArchitecture.values.byName(
        a['architecture'] as String,
      );
      a['url'] = trust.artifactUrl(
        60,
        platform,
        architecture,
        a['sha256'] as String,
      );
    }
    return data;
  }

  setUpAll(() async {
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final public = await key.extractPublicKey() as SimplePublicKey;
    pin = fixture.b64(public.bytes);
    trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: origin,
      webOrigin: fixture.webOrigin,
      keys: {'fixture': public.bytes},
      githubReleases: true,
    );
    catalog = await fixture.sign(githubPayload(), key);
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('github-ota-test-');
    store = MemoryStore();
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  Future<OtaDecision> offer() => OtaGate(trust, store).evaluate(
    catalog,
    now: fixture.now,
    platform: OtaPlatform.android,
    architecture: OtaArchitecture.arm64,
    installedBuild: 59,
    installedVersion: '0.8.2',
  );

  test('fixed repository, versioned release tag and channel catalog', () async {
    final result = await offer();
    expect(
      result.artifact!.url,
      '$origin/$repository/releases/download/pilot-b60/Skolary-android-universal-${fixture.digest}.apk',
    );
    expect(
      trust.catalogUri.toString(),
      'https://raw.githubusercontent.com/$repository/main/channels/pilot/manifest.json',
    );
    final config = OtaNativeConfiguration.parse(
      channel: 'pilot',
      origin: origin,
      webOrigin: fixture.webOrigin,
      keyId: 'fixture',
      publicKey: pin,
      abi: Abi.windowsX64,
      githubReleases: true,
    );
    expect(config!.trust.githubReleases, isTrue);
    expect(
      OtaNativeConfiguration.parse(
        channel: 'pilot',
        origin: fixture.origin,
        webOrigin: fixture.webOrigin,
        keyId: 'fixture',
        publicKey: pin,
        abi: Abi.windowsX64,
        githubReleases: true,
      ),
      isNull,
    );
  });

  test('signed but noncanonical GitHub locations rejected', () async {
    final data = githubPayload();
    final a = (data['artifacts'] as List).first as Map<String, dynamic>;
    final correct = a['url'] as String;
    for (final bad in [
      correct.replaceFirst(repository, 'someone/Other'),
      correct.replaceFirst(repository, 'byJStudios/Skolary-Releases'),
      correct.replaceFirst('pilot-b60', 'stable-b60'),
      correct.replaceFirst('pilot-b60', 'latest'),
      '$correct?token=untrusted',
      correct.replaceFirst(origin, 'https://github.com.example.invalid'),
    ]) {
      a['url'] = bad;
      final signed = await fixture.sign(data, key);
      await expectLater(
        OtaManifest.verify(signed, trust, fixture.now),
        throwsFormatException,
      );
    }
  });

  test(
    'raw catalog text accepted only with valid signature, never redirects',
    () async {
      final c = Client((req) async {
        expect(req.url, trust.catalogUri);
        expect(req.followRedirects, isFalse);
        expect(req.headers['authorization'], isNull);
        return response(
          utf8.encode(catalog),
          headers: {'content-type': 'text/plain; charset=utf-8'},
        );
      });
      final t = OtaNativeTransport(
        OtaGate(trust, store),
        clientFactory: () => c,
      );
      expect(
        (await t.check(
          now: fixture.now,
          platform: OtaPlatform.android,
          architecture: OtaArchitecture.arm64,
          installedBuild: 59,
          installedVersion: '0.8.2',
        )).status,
        OtaStatus.available,
      );
      final redir = Client(
        (_) async => response(
          [],
          status: 302,
          headers: {
            'location': 'https://release-assets.githubusercontent.com/other',
          },
        ),
      );
      final t2 = OtaNativeTransport(
        OtaGate(trust, store),
        clientFactory: () => redir,
      );
      await expectLater(
        t2.check(
          now: fixture.now,
          platform: OtaPlatform.android,
          architecture: OtaArchitecture.arm64,
          installedBuild: 59,
          installedVersion: '0.8.2',
        ),
        throwsA(isA<OtaTransferException>()),
      );
    },
  );

  test('one GitHub CDN redirect verifies exact bytes without credentials', () async {
    final decision = await offer();
    const cdn =
        'https://release-assets.githubusercontent.com/github-production-release-asset/fixture?sig=synthetic';
    var calls = 0;
    final c = Client((req) async {
      expect(req.followRedirects, isFalse);
      expect(req.maxRedirects, 0);
      expect(req.headers['authorization'], isNull);
      expect(req.headers['cookie'], isNull);
      calls++;
      if (calls == 1) {
        expect(req.url.toString(), decision.artifact!.url);
        return response([], status: 302, headers: {'location': cdn});
      }
      expect(req.url.toString(), cdn);
      return response(
        fixture.content,
        headers: {'content-type': 'application/octet-stream'},
      );
    });
    final t = OtaNativeTransport(OtaGate(trust, store), clientFactory: () => c);
    final staged = await t.stage(decision, root);
    expect(calls, 2);
    expect(await staged.file.readAsBytes(), fixture.content);
    await staged.discard();
  });

  test(
    'untrusted CDN host, scheme, userinfo, port and second hop rejected',
    () async {
      final decision = await offer();
      for (final bad in [
        'https://other.invalid/file',
        'https://release-assets.githubusercontent.com.example.invalid/file',
        'http://release-assets.githubusercontent.com/file',
        'https://user@release-assets.githubusercontent.com/file',
        'https://release-assets.githubusercontent.com:8443/file',
        'https://release-assets.githubusercontent.com/file#fragment',
        '/relative',
      ]) {
        var calls = 0;
        final c = Client((_) async {
          calls++;
          return response([], status: 302, headers: {'location': bad});
        });
        final t = OtaNativeTransport(
          OtaGate(trust, store),
          clientFactory: () => c,
        );
        await expectLater(
          t.stage(decision, root),
          throwsA(isA<OtaTransferException>()),
        );
        expect(calls, 1);
        expect(await root.list().toList(), isEmpty);
      }
      var calls = 0;
      final c = Client((_) async {
        calls++;
        return response(
          [],
          status: 302,
          headers: {
            'location': 'https://objects.githubusercontent.com/fixture',
          },
        );
      });
      await expectLater(
        OtaNativeTransport(
          OtaGate(trust, store),
          clientFactory: () => c,
        ).stage(decision, root),
        throwsA(isA<OtaTransferException>()),
      );
      expect(calls, 2);
    },
  );

  test('trusted CDN cannot substitute same-length artifact', () async {
    final decision = await offer();
    var calls = 0;
    final c = Client((_) async {
      calls++;
      if (calls == 1) {
        return response(
          [],
          status: 302,
          headers: {
            'location': 'https://release-assets.githubusercontent.com/fixture',
          },
        );
      }
      return response(
        List.filled(fixture.content.length, 65),
        headers: {'content-type': 'application/octet-stream'},
      );
    });
    await expectLater(
      OtaNativeTransport(
        OtaGate(trust, store),
        clientFactory: () => c,
      ).stage(decision, root),
      throwsFormatException,
    );
    expect(await root.list().toList(), isEmpty);
  });
}
