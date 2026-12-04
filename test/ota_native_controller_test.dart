import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_native_controller.dart';
import 'package:schul_manager_2/core/updates/ota_native_transport.dart';

import 'ota_manifest_test.dart' as fixture;
import 'ota_gate_test.dart' show MemoryStore;
import 'ota_native_transport_test.dart' show Client, response;

void main() {
  late Directory root;
  late KeyPair key;
  late OtaTrust trust;
  late MemoryStore store;
  late String catalog;
  late OtaNativeController controller;
  late int catalogCalls, artifactCalls;
  late bool offline;
  late Completer<void>? releaseDownload;

  setUpAll(() async {
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final public = await key.extractPublicKey() as SimplePublicKey;
    trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: fixture.origin,
      webOrigin: fixture.webOrigin,
      keys: {'fixture': public.bytes},
    );
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('skolary-ota-controller-');
    store = MemoryStore();
    catalog = await fixture.sign(fixture.payload(), key);
    catalogCalls = 0;
    artifactCalls = 0;
    offline = false;
    releaseDownload = null;
    final transport = OtaNativeTransport(
      OtaGate(trust, store),
      clientFactory: () => Client((req) async {
        if (req.url.path.endsWith('/manifest.json')) {
          catalogCalls++;
          return response(utf8.encode(catalog), status: offline ? 503 : 200);
        }
        artifactCalls++;
        final release = releaseDownload;
        if (release != null) {
          await release.future;
        }
        return response(
          fixture.content,
          headers: {'content-type': 'application/octet-stream'},
        );
      }),
    );
    controller = OtaNativeController(
      transport: transport,
      stagingRoot: root,
      platform: OtaPlatform.android,
      architecture: OtaArchitecture.arm64,
      installedBuild: 59,
      installedVersion: '0.8.2',
      clock: () => fixture.now,
    );
  });
  tearDown(() async {
    await controller.close();
    await root.delete(recursive: true);
  });

  test(
    'check exposes verified version and notes without downloading',
    () async {
      await controller.check();
      expect(controller.phase, OtaPhase.available);
      expect(controller.manifest!.version, '0.9.0');
      expect(controller.manifest!.notes['de'], isNotEmpty);
      expect(artifactCalls, 0);
    },
  );
  test('explicit download, progress, disk recheck and discard', () async {
    await controller.check();
    await controller.download();
    expect(controller.phase, OtaPhase.staged);
    expect(controller.received, fixture.content.length);
    expect(controller.total, controller.received);
    expect(await controller.recheckStaged(), isTrue);
    await controller.discard();
    expect(controller.phase, OtaPhase.idle);
    expect(await root.list().toList(), isEmpty);
  });
  test(
    'duplicate check is coalesced and download requires verified offer',
    () async {
      await controller.download();
      expect(artifactCalls, 0);
      await Future.wait([controller.check(), controller.check()]);
      expect(catalogCalls, 1);
      releaseDownload = Completer<void>();
      final first = controller.download();
      final second = controller.download();
      releaseDownload!.complete();
      await Future.wait([first, second]);
      expect(artifactCalls, 1);
    },
  );
  test('offline failure removes old offer and never downloads', () async {
    await controller.check();
    offline = true;
    await controller.check();
    expect(controller.phase, OtaPhase.failed);
    expect(controller.manifest, isNull);
    await controller.download();
    expect(artifactCalls, 0);
  });
  test('tampered staged artifact is discarded', () async {
    await controller.check();
    await controller.download();
    final file =
        await root.list(recursive: true).where((e) => e is File).single as File;
    await file.writeAsBytes([1, 2, 3], flush: true);
    expect(await controller.recheckStaged(), isFalse);
    expect(controller.phase, OtaPhase.rejected);
    expect(controller.hasStagedArtifact, isFalse);
  });
  test('newer watermark invalidates staged artifact', () async {
    await controller.check();
    await controller.download();
    final newer = await fixture.sign(
      fixture.payload(build: 61, sequence: 2),
      key,
    );
    await OtaGate(trust, store).evaluate(
      newer,
      now: fixture.now,
      platform: OtaPlatform.android,
      architecture: OtaArchitecture.arm64,
      installedBuild: 59,
      installedVersion: '0.8.2',
    );
    expect(await controller.recheckStaged(), isFalse);
    expect(controller.phase, OtaPhase.rejected);
    expect(await root.list().toList(), isEmpty);
  });
  test('cancellation returns to idle and permits another check', () async {
    await controller.check();
    releaseDownload = Completer<void>();
    final pending = controller.download();
    while (artifactCalls == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    controller.cancel();
    releaseDownload!.complete();
    await pending;
    expect(controller.phase, OtaPhase.idle);
    expect(await root.list().toList(), isEmpty);
    await controller.check();
    expect(controller.phase, OtaPhase.available);
  });

  test('cancel and close during download leave no staged file', () async {
    await controller.check();
    releaseDownload = Completer<void>();
    final pending = controller.download();
    while (artifactCalls == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    controller.cancel();
    final closing = controller.close();
    releaseDownload!.complete();
    await Future.wait([pending, closing]);
    expect(await root.list().toList(), isEmpty);
  });
}
