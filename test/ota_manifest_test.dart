import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';

const origin = 'https://updates.example.invalid';
const webOrigin = 'https://web.example.invalid';
final now = DateTime.utc(2026, 12, 3);
final content = utf8.encode('synthetic artifact, not an installer');
final digest = crypto.sha256.convert(content).toString();

Map<String, dynamic> payload({
  int sequence = 1,
  int build = 60,
  String version = '0.9.0',
  String channel = 'pilot',
}) => {
  'format': 'skolary-ota-manifest-v1',
  'channel': channel,
  'sequence': sequence,
  'version': version,
  'build': build,
  'minimumClientBuild': 57,
  'sourceCommit': 'a' * 40,
  'publishedAt': now.millisecondsSinceEpoch ~/ 1000,
  'notes': {'de': 'Testveröffentlichung', 'en': 'Test release'},
  'artifacts': [
    for (final (platform, arch, ext) in [
      ('android', 'universal', 'apk'),
      ('windows', 'x64', 'exe'),
    ])
      {
        'platform': platform,
        'architecture': arch,
        'url': '$origin/releases/$channel/$build/$platform/$arch/$digest.$ext',
        'sha256': digest,
        'bytes': content.length,
      },
  ],
  'web': {'entry': '$webOrigin/private-preview/', 'staticVersion': 'b' * 64},
};

String b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Future<String> sign(
  Map<String, dynamic> data,
  KeyPair key, {
  String id = 'fixture',
}) async {
  final bytes = utf8.encode(jsonEncode(data));
  final signature = await Ed25519().sign([
    ...utf8.encode('Skolary OTA manifest v1\n$id\n'),
    ...bytes,
  ], keyPair: key);
  return jsonEncode({
    'format': 'skolary-ota-envelope-v1',
    'keyId': id,
    'payload': b64(bytes),
    'signature': b64(signature.bytes),
  });
}

void main() {
  late KeyPair key;
  late OtaTrust trust;
  setUpAll(() async {
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final publicKey = await key.extractPublicKey() as SimplePublicKey;
    trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: origin,
      webOrigin: webOrigin,
      keys: {'fixture': publicKey.bytes},
    );
  });
  Future<OtaManifest> verify(Map<String, dynamic> data) async =>
      OtaManifest.verify(await sign(data, key), trust, now);
  OtaDecision decide(
    OtaManifest m, {
    int build = 59,
    String version = '0.8.2',
    OtaWatermark? previous,
    OtaPlatform platform = OtaPlatform.android,
    OtaArchitecture arch = OtaArchitecture.arm64,
  }) => OtaDecision.assess(
    m,
    channel: OtaChannel.pilot,
    platform: platform,
    architecture: arch,
    installedBuild: build,
    installedVersion: version,
    previous: previous,
  );

  test(
    'Pilot bridge shows Stable while decisions use the signed build',
    () async {
      final update = await verify(
        payload(sequence: 9, version: '1.1.1', build: 97),
      );
      expect(update.displayVersion, 'v1.1.1 Stable');
      expect(
        decide(update, build: 96, version: '1.1.0').status,
        OtaStatus.available,
      );
      expect(
        decide(update, build: 97, version: '1.1.1').status,
        OtaStatus.current,
      );
      expect((await verify(payload())).displayVersion, 'v0.9.0 Pilot');
    },
  );

  test(
    'signed fixture selects Android universal, Windows x64, and web',
    () async {
      final m = await verify(payload());
      expect(decide(m).status, OtaStatus.available);
      expect(decide(m).artifact!.architecture, OtaArchitecture.universal);
      expect(
        decide(
          m,
          platform: OtaPlatform.windows,
          arch: OtaArchitecture.x64,
        ).artifact!.platform,
        OtaPlatform.windows,
      );
      expect(decide(m, platform: OtaPlatform.web).status, OtaStatus.available);
      expect(m.webEntry, '$webOrigin/private-preview/');
      expect(
        decide(m, platform: OtaPlatform.windows).status,
        OtaStatus.unavailable,
      );
      expect(decide(m, build: 60, version: '0.9.0').status, OtaStatus.current);
      expect(decide(m, build: 56).status, OtaStatus.manualUpgradeRequired);
    },
  );

  test('rejects tampered payload, unknown key and wrong signer', () async {
    final env = jsonDecode(await sign(payload(), key)) as Map<String, dynamic>;
    env['payload'] = b64(utf8.encode(jsonEncode(payload(build: 61))));
    await expectLater(
      OtaManifest.verify(jsonEncode(env), trust, now),
      throwsFormatException,
    );
    await expectLater(
      OtaManifest.verify(await sign(payload(), key, id: 'unknown'), trust, now),
      throwsFormatException,
    );
    final other = await Ed25519().newKeyPair();
    await expectLater(
      OtaManifest.verify(await sign(payload(), other), trust, now),
      throwsFormatException,
    );
  });

  test('strict JSON and base64 reject duplicate keys and padding', () async {
    final raw = await sign(payload(), key);
    final env = jsonDecode(raw) as Map<String, dynamic>;
    env['signature'] = '${env['signature']}=';
    await expectLater(
      OtaManifest.verify(jsonEncode(env), trust, now),
      throwsFormatException,
    );
    final duplicate = raw.replaceFirst(
      '"keyId":"fixture"',
      '"keyId":"fixture","keyId":"fixture"',
    );
    await expectLater(
      OtaManifest.verify(duplicate, trust, now),
      throwsFormatException,
    );
    await expectLater(
      OtaManifest.verify(' $raw', trust, now),
      throwsFormatException,
    );
  });

  test(
    'rejects authentic but invalid channel, version, timestamp and fields',
    () async {
      for (final bad in [
        payload(channel: 'stable'),
        payload(version: '00.9.0'),
        payload()..['publishedAt'] = now.millisecondsSinceEpoch ~/ 1000 + 301,
        payload()..['unknown'] = true,
        payload()..['sequence'] = 0,
        payload()..['minimumClientBuild'] = 61,
        payload()..['notes'] = {'de': 'Only German'},
      ]) {
        await expectLater(verify(bad), throwsFormatException);
      }
    },
  );

  test(
    'signed arbitrary URL, missing platform, duplicate target are rejected',
    () async {
      for (final url in [
        'https://other.invalid/release.apk',
        '$origin/releases/pilot/60/android/universal/$digest.apk?extra=1',
        '$origin/releases/pilot/60/android/universal/../$digest.apk',
      ]) {
        final bad = payload();
        bad['artifacts'][0]['url'] = url;
        await expectLater(verify(bad), throwsFormatException);
      }
      final duplicate = payload();
      duplicate['artifacts'].add(duplicate['artifacts'][0]);
      await expectLater(verify(duplicate), throwsFormatException);
      final missing = payload();
      missing['artifacts'][1] = missing['artifacts'][0];
      await expectLater(verify(missing), throwsFormatException);
      final web = payload();
      web['web']['entry'] = 'https://other.invalid/private-preview/';
      await expectLater(verify(web), throwsFormatException);
    },
  );

  test(
    'watermark rejects rollback and equivocation; newer release allowed',
    () async {
      final m = await verify(payload(sequence: 4, build: 64));
      final previous = OtaWatermark.fromManifest(m);
      expect(decide(m, previous: previous).status, OtaStatus.available);
      expect(
        decide(
          await verify(payload(sequence: 3, build: 65)),
          previous: previous,
        ).status,
        OtaStatus.rejected,
      );
      expect(
        decide(
          await verify(payload(sequence: 5, build: 63)),
          previous: previous,
        ).status,
        OtaStatus.rejected,
      );
      expect(
        decide(
          await verify(payload(sequence: 4, build: 65)),
          previous: previous,
        ).status,
        OtaStatus.rejected,
      );
      expect(
        decide(
          await verify(payload(sequence: 5, build: 65)),
          previous: previous,
        ).status,
        OtaStatus.available,
      );
      expect(
        decide(await verify(payload(version: '0.8.1'))).status,
        OtaStatus.rejected,
      );
      expect(
        decide(
          m,
          previous: const OtaWatermark(OtaChannel.stable, 1, 60, 'x'),
        ).status,
        OtaStatus.rejected,
      );
    },
  );

  test(
    'stream verification catches changed, incomplete and oversized artifacts',
    () async {
      final artifact = decide(await verify(payload())).artifact!;
      await verifyOtaArtifact(
        Stream.fromIterable([content.sublist(0, 3), content.sublist(3)]),
        artifact,
      );
      for (final bad in [
        content.sublist(1),
        [...content, 0],
        [content.first ^ 1, ...content.skip(1)],
        [256, ...content.skip(1)],
      ]) {
        await expectLater(
          verifyOtaArtifact(Stream.value(bad), artifact),
          throwsFormatException,
        );
      }
    },
  );

  test('trust roots must be exact HTTPS origins', () {
    for (final bad in [
      'http://example.invalid',
      'https://example.invalid/a',
      'https://user@example.invalid',
      'https://example.invalid?x=1',
    ]) {
      expect(
        () => OtaTrust(
          channel: OtaChannel.pilot,
          artifactOrigin: bad,
          webOrigin: webOrigin,
          keys: {},
        ),
        throwsFormatException,
      );
    }
  });
}
