import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:cryptography/cryptography.dart';

import 'ota_manifest_test.dart' as fixture;

class MemoryStore implements OtaWatermarkStore {
  final values = <OtaChannel, String>{};
  bool failWrites = false;
  String? intervening;
  int writes = 0;
  @override
  Future<String?> read(OtaChannel channel) async => values[channel];
  @override
  Future<bool> compareAndSet(
    OtaChannel channel,
    String? expected,
    String next,
  ) async {
    writes++;
    if (failWrites) throw StateError('Storage offline');
    if (intervening != null) {
      values[channel] = intervening!;
      intervening = null;
    }
    if (values[channel] != expected) return false;
    values[channel] = next;
    return true;
  }
}

void main() {
  late KeyPair key;
  late OtaTrust trust;
  setUpAll(() async {
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final publicKey = await key.extractPublicKey() as SimplePublicKey;
    trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: fixture.origin,
      webOrigin: fixture.webOrigin,
      keys: {'fixture': publicKey.bytes},
    );
  });
  Future<OtaDecision> check(
    MemoryStore store, {
    int build = 60,
    int sequence = 1,
  }) async {
    final envelope = await fixture.sign(
      fixture.payload(build: build, sequence: sequence),
      key,
    );
    return OtaGate(trust, store).evaluate(
      envelope,
      now: fixture.now,
      platform: OtaPlatform.android,
      architecture: OtaArchitecture.arm64,
      installedBuild: 59,
      installedVersion: '0.8.2',
    );
  }

  test(
    'watermark survives gate recreation and rejects older signed releases',
    () async {
      final store = MemoryStore();
      expect(
        (await check(store, build: 64, sequence: 4)).status,
        OtaStatus.available,
      );
      expect(
        (await check(store, build: 63, sequence: 3)).status,
        OtaStatus.rejected,
      );
      expect(
        decodeOtaWatermark(
          store.values[OtaChannel.pilot]!,
          OtaChannel.pilot,
        ).build,
        64,
      );
      expect(store.writes, 1);
    },
  );
  test(
    'an already accepted build cannot be republished with a different manifest',
    () async {
      final store = MemoryStore();
      expect(
        (await check(store, build: 64, sequence: 4)).status,
        OtaStatus.available,
      );
      expect(
        (await check(store, build: 64, sequence: 5)).status,
        OtaStatus.rejected,
      );
      expect(store.writes, 1);
    },
  );
  test('storage failure blocks the offer', () async {
    final store = MemoryStore()..failWrites = true;
    await expectLater(check(store), throwsStateError);
    expect(store.values, isEmpty);
  });
  test('concurrent newer write wins over stale offer', () async {
    final store = MemoryStore();
    final newer = OtaManifest.verify(
      await fixture.sign(fixture.payload(build: 65, sequence: 5), key),
      trust,
      fixture.now,
    );
    store.intervening = encodeOtaWatermark(
      OtaWatermark.fromManifest(await newer),
    );
    expect(
      (await check(store, build: 64, sequence: 4)).status,
      OtaStatus.rejected,
    );
    expect(
      decodeOtaWatermark(
        store.values[OtaChannel.pilot]!,
        OtaChannel.pilot,
      ).build,
      65,
    );
  });
  test('corrupt persisted watermark is not silently reset', () async {
    final store = MemoryStore()..values[OtaChannel.pilot] = '{}';
    await expectLater(check(store), throwsFormatException);
    expect(store.writes, 0);
    expect(store.values[OtaChannel.pilot], '{}');
  });
  test('watermarks reject invalid ranges and wrong channels', () {
    expect(
      () =>
          encodeOtaWatermark(const OtaWatermark(OtaChannel.pilot, 0, 60, 'a')),
      throwsFormatException,
    );
    final raw = encodeOtaWatermark(
      OtaWatermark(OtaChannel.pilot, 1, 60, 'a' * 64),
    );
    expect(
      () => decodeOtaWatermark(raw, OtaChannel.stable),
      throwsFormatException,
    );
  });
}
