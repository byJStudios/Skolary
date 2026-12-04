import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_native_service.dart';
import 'package:schul_manager_2/core/updates/ota_native_transport.dart';

import '../scripts/ota_release_draft.dart';
import 'ota_gate_test.dart' show MemoryStore;
import 'ota_manifest_test.dart' as fixture;
import 'ota_native_transport_test.dart' show Client, response;

void main() {
  test('private owner channel signs, authenticates and stages only its Android artifact', () async {
    final key = await Ed25519().newKeyPairFromSeed(List.filled(32, 71));
    final pin = (await key.extractPublicKey()).bytes;
    final trust = OtaTrust(
      channel: OtaChannel.owner,
      artifactOrigin: fixture.origin,
      webOrigin: fixture.webOrigin,
      keys: {'owner-fixture': pin},
    );
    final public = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: fixture.origin,
      webOrigin: fixture.webOrigin,
      keys: {'owner-fixture': pin},
    );
    final root = await Directory.systemTemp.createTemp('owner-ota-fixture-');
    try {
      final file = await File('${root.path}/synthetic.apk')
          .writeAsBytes(fixture.content);
      final draft = await ReleaseDraft.prepare(
        trust: trust,
        keyId: 'owner-fixture',
        version: '0.9.0',
        build: 65,
        sequence: 1,
        minimumClientBuild: 64,
        sourceCommit: 'a' * 40,
        publishedAt: fixture.now,
        notes: {
          'de': 'Bestätigung: größere Fläche, Überprüfung',
          'en': 'Owner fixture',
        },
        webStaticVersion: 'b' * 64,
        inputs: [
          ReleaseInput(OtaPlatform.android, OtaArchitecture.arm64, file),
        ],
      );
      final sig = await Ed25519().sign(draft.signingMessage, keyPair: key);
      final raw = await draft.finalize(sig.bytes, now: fixture.now);
      final manifest = await OtaManifest.verify(raw, trust, fixture.now);
      expect(manifest.artifacts, hasLength(1));
      expect(manifest.notes['de'], 'Bestätigung: größere Fläche, Überprüfung');
      await expectLater(
        OtaManifest.verify(raw, public, fixture.now),
        throwsFormatException,
      );
      expect(
        () => OtaTrust(
          channel: OtaChannel.owner,
          artifactOrigin: 'https://github.com',
          webOrigin: fixture.webOrigin,
          keys: {'owner-fixture': pin},
          githubReleases: true,
        ),
        throwsFormatException,
      );
      expect(
        OtaNativeConfiguration.parse(
          channel: 'owner',
          origin: fixture.origin,
          webOrigin: fixture.webOrigin,
          keyId: 'owner-fixture',
          publicKey: fixture.b64(pin),
          abi: Abi.windowsX64,
        ),
        isNull,
      );
      expect(
        OtaNativeConfiguration.parse(
          channel: 'owner',
          origin: fixture.origin,
          webOrigin: fixture.webOrigin,
          keyId: 'owner-fixture',
          publicKey: fixture.b64(pin),
          abi: Abi.androidArm64,
        ),
        isNotNull,
      );
      final store = MemoryStore();
      expect(
        () => OtaNativeTransport(OtaGate(trust, store)),
        throwsArgumentError,
      );
      expect(
        () => OtaNativeTransport(
          OtaGate(public, store),
          ownerTokenProvider: () async => 'fixture.payload.signature',
        ),
        throwsArgumentError,
      );
      var requests = 0;
      final transport = OtaNativeTransport(
        OtaGate(trust, store),
        ownerTokenProvider: () async => 'fixture.payload.signature',
        clientFactory: () => Client((r) async {
          requests++;
          expect(r.url.origin, fixture.origin);
          expect(
            r.headers['authorization'],
            'Bearer fixture.payload.signature',
          );
          expect(r.followRedirects, isFalse);
          if (r.url == trust.catalogUri) return response(utf8.encode(raw));
          expect(r.url.toString(), manifest.artifacts.single.url);
          return response(
            fixture.content,
            headers: {'content-type': 'application/octet-stream'},
          );
        }),
      );
      final offer = await transport.check(
        now: fixture.now,
        platform: OtaPlatform.android,
        architecture: OtaArchitecture.arm64,
        installedBuild: 64,
        installedVersion: '0.9.0',
      );
      expect(offer.status, OtaStatus.available);
      final staged = await transport.stage(offer, root);
      expect(await staged.file.readAsBytes(), fixture.content);
      await staged.discard();
      expect(requests, 2);
      final blocked = OtaNativeTransport(
        OtaGate(trust, MemoryStore()),
        ownerTokenProvider: () async => 'fixture.payload.signature',
        clientFactory: () => Client(
          (r) async => response(
            [],
            status: 302,
            headers: {'location': 'https://external.example.invalid/'},
          ),
        ),
      );
      await expectLater(
        blocked.check(
          now: fixture.now,
          platform: OtaPlatform.android,
          architecture: OtaArchitecture.arm64,
          installedBuild: 64,
          installedVersion: '0.9.0',
        ),
        throwsA(isA<OtaTransferException>()),
      );
    } finally {
      await root.delete(recursive: true);
    }
  });
}
