import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_gate.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_native_controller.dart';
import 'package:schul_manager_2/core/updates/ota_native_transport.dart';
import 'package:schul_manager_2/core/updates/ota_platform_inspection.dart';
import 'package:schul_manager_2/core/updates/ota_android_installer.dart';
import 'package:schul_manager_2/core/updates/ota_windows_installer.dart';

import 'ota_manifest_test.dart' as fixture;
import 'ota_gate_test.dart' show MemoryStore;
import 'ota_native_transport_test.dart' show Client, response;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('jstudios/skolary/ota_inspection');
  const installChannel = MethodChannel('jstudios/skolary/ota_install');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late KeyPair key;
  late OtaTrust trust;
  late MemoryStore store;
  late OtaNativeController controller;
  late String catalog;
  late List<MethodCall> calls;
  late List<MethodCall> installCalls;
  late Future<dynamic> Function(MethodCall) installHandler;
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
    root = await Directory.systemTemp.createTemp('ota-platform-test-');
    store = MemoryStore();
    catalog = await fixture.sign(fixture.payload(), key);
    calls = [];
    installCalls = [];
    installHandler = (call) async =>
        call.method == 'installAndroid' ? 'sourcePermissionRequired' : true;
    messenger.setMockMethodCallHandler(installChannel, (call) {
      installCalls.add(call);
      return installHandler(call);
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'compatible';
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(installChannel, null);
    await controller.close();
    await root.delete(recursive: true);
  });
  OtaNativeController make({
    OtaPlatform platform = OtaPlatform.android,
    String pin = '',
    bool install = false,
    bool winInstall = false,
    bool manifestTrust = false,
  }) => OtaNativeController(
    transport: OtaNativeTransport(
      OtaGate(trust, store),
      clientFactory: () => Client((req) async {
        if (req.url.path.endsWith('/manifest.json')) {
          return response(utf8.encode(catalog));
        }
        return response(
          fixture.content,
          headers: {'content-type': 'application/octet-stream'},
        );
      }),
    ),
    stagingRoot: root,
    platform: platform,
    architecture: platform == OtaPlatform.android
        ? OtaArchitecture.arm64
        : OtaArchitecture.x64,
    installedBuild: 59,
    installedVersion: '0.8.2',
    clock: () => fixture.now,
    androidInstaller: install
        ? const OtaAndroidInstaller(channel: installChannel)
        : null,
    windowsInstaller: winInstall
        ? OtaWindowsInstaller(
            channel: channel,
            publisherSha256: pin,
            manifestTrust: manifestTrust,
          )
        : null,
    inspector: OtaPlatformInspector(
      channel: channel,
      windowsPublisherSha256: pin,
      windowsManifestTrust: manifestTrust,
    ),
  );

  Future<void> stage() async {
    await controller.check();
    await controller.download();
    expect(controller.phase, OtaPhase.staged);
  }

  test(
    'Android sends only exact verified artifact and installed build',
    () async {
      controller = make();
      expect(
        await controller.inspectStagedForInstall(),
        OtaInstallInspection.notStaged,
      );
      expect(calls, isEmpty);
      await stage();
      expect(
        await controller.inspectStagedForInstall(),
        OtaInstallInspection.compatible,
      );
      final call = calls.single;
      expect(call.method, 'inspectAndroid');
      final args = call.arguments as Map;
      expect(args['sha256'], fixture.digest);
      expect(args['bytes'], fixture.content.length);
      expect(args['installedBuild'], 59);
      expect(args['build'], 60);
      expect(args['version'], '0.9.0');
      expect(File(args['path'] as String).existsSync(), isTrue);
      expect(args.containsKey('publisherSha256'), isFalse);
      expect(controller.phase, OtaPhase.staged);
    },
  );
  test(
    'Windows refuses missing publisher pin without native request',
    () async {
      controller = make(platform: OtaPlatform.windows);
      await stage();
      expect(
        await controller.inspectStagedForInstall(),
        OtaInstallInspection.missingPublisher,
      );
      expect(calls, isEmpty);
    },
  );
  test('manifest-only Windows handoff verifies offer and keeps preparation separate', () async {
    controller = make(
      platform: OtaPlatform.windows,
      winInstall: true,
      manifestTrust: true,
    );
    await stage();
    expect(controller.canInstall, isTrue);
    expect(
      await controller.inspectStagedForInstall(),
      OtaInstallInspection.compatible,
    );
    expect((calls.single.arguments as Map)['publisherSha256'], '');
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'prepareWindowsInstall'
          ? 'prepared:31'
          : 'launched';
    });
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.launched,
    );
    expect(calls.map((c) => c.method), [
      'prepareWindowsInstall',
      'launchWindowsInstall',
    ]);
    expect((calls.first.arguments as Map)['sha256'], fixture.digest);
    expect((calls.first.arguments as Map)['publisherSha256'], '');
  });

  test(
    'manifest trust does not accept a malformed configured publisher',
    () async {
      controller = make(
        platform: OtaPlatform.windows,
        pin: 'invalid',
        winInstall: true,
        manifestTrust: true,
      );
      await stage();
      expect(controller.canInstall, isFalse);
      expect(
        await controller.inspectStagedForInstall(),
        OtaInstallInspection.missingPublisher,
      );
      expect(calls, isEmpty);
    },
  );

  test(
    'manifest trust rejects altered download before native handoff',
    () async {
      controller = make(
        platform: OtaPlatform.windows,
        winInstall: true,
        manifestTrust: true,
      );
      await stage();
      final staged = root.listSync(recursive: true).whereType<File>().single;
      await staged.writeAsBytes([1, 2, 3]);
      expect(
        await controller.installStaged(() => true),
        OtaInstallOutcome.notReady,
      );
      expect(calls, isEmpty);
    },
  );

  test('Windows sends exact version components and pinned publisher', () async {
    controller = make(platform: OtaPlatform.windows, pin: 'c' * 64);
    await stage();
    expect(
      await controller.inspectStagedForInstall(),
      OtaInstallInspection.compatible,
    );
    final args = calls.single.arguments as Map;
    expect(calls.single.method, 'inspectWindows');
    expect(args['publisherSha256'], 'c' * 64);
    expect(
      [args['major'], args['minor'], args['patch'], args['build']],
      [0, 9, 0, 60],
    );
  });
  test('tampered staged file never reaches native platform', () async {
    controller = make();
    await stage();
    final file =
        await root.list(recursive: true).where((e) => e is File).single as File;
    await file.writeAsBytes([1, 2, 3], flush: true);
    expect(
      await controller.inspectStagedForInstall(),
      OtaInstallInspection.integrityFailed,
    );
    expect(calls, isEmpty);
    expect(controller.phase, OtaPhase.rejected);
    expect(await root.list().toList(), isEmpty);
  });
  test(
    'native mismatch, unexpected result and missing plugin are not success',
    () async {
      controller = make();
      await stage();
      for (final value in [
        'packageMismatch',
        'signerMismatch',
        'versionMismatch',
        'unrecognized',
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => value);
        expect(
          await controller.inspectStagedForInstall(),
          value == 'unrecognized'
              ? OtaInstallInspection.unavailable
              : OtaInstallInspection.values.byName(value),
        );
      }
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(installChannel, null);
      expect(
        await controller.inspectStagedForInstall(),
        OtaInstallInspection.unavailable,
      );
      expect(controller.phase, OtaPhase.staged);
    },
  );
  test(
    'catalog advancement while native preflight is active invalidates result',
    () async {
      controller = make();
      await stage();
      final entered = Completer<void>(), release = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (_) async {
        entered.complete();
        await release.future;
        return 'compatible';
      });
      final pending = controller.inspectStagedForInstall();
      await entered.future;
      expect(
        await controller.inspectStagedForInstall(),
        OtaInstallInspection.notStaged,
      );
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
      release.complete();
      expect(await pending, OtaInstallInspection.integrityFailed);
      expect(controller.phase, OtaPhase.rejected);
    },
  );

  test('Android handoff only sends verified staged bytes after explicit safety check', () async {
    controller = make(install: true);
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.notReady,
    );
    await stage();
    expect(
      await controller.installStaged(() => false),
      OtaInstallOutcome.notReady,
    );
    expect(installCalls, isEmpty);
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.sourcePermissionRequired,
    );
    expect(controller.phase, OtaPhase.staged);
    final call = installCalls.single;
    expect(call.method, 'installAndroid');
    final args = call.arguments as Map;
    expect(args['sha256'], fixture.digest);
    expect(args['bytes'], fixture.content.length);
    expect(args['build'], 60);
    expect(args['installedBuild'], 59);
    expect(File(args['path'] as String).existsSync(), isTrue);
    expect(await controller.openSourceSettings(), isTrue);
    expect(installCalls.last.method, 'openSourceSettings');
  });

  test('Android cancellation retains verified download and does not report installed', () async {
    controller = make(install: true);
    await stage();
    installHandler = (_) async => 'cancelled';
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.cancelled,
    );
    expect(controller.phase, OtaPhase.staged);
    expect(controller.hasStagedArtifact, isTrue);
  });

  test(
    'Android handoff refuses changed staged file before any native call',
    () async {
      controller = make(install: true);
      await stage();
      final staged = root.listSync(recursive: true).whereType<File>().single;
      await staged.writeAsBytes([1, 2, 3]);
      expect(
        await controller.installStaged(() => true),
        OtaInstallOutcome.notReady,
      );
      expect(installCalls, isEmpty);
      expect(controller.phase, OtaPhase.rejected);
      expect(controller.hasStagedArtifact, isFalse);
    },
  );

  test('Android terminal completion clears staged file without declaring old process current', () async {
    controller = make(install: true);
    await stage();
    installHandler = (_) async => 'completed';
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.completed,
    );
    expect(controller.phase, OtaPhase.idle);
    expect(controller.hasStagedArtifact, isFalse);
  });

  test('Windows requires pinned publisher and exact staged offer', () async {
    controller = make(platform: OtaPlatform.windows, winInstall: true);
    await stage();
    expect(controller.canInstall, isFalse);
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.notReady,
    );
    expect(calls, isEmpty);
  });

  test(
    'Windows preparation and launch are separate, exact, single-use calls',
    () async {
      controller = make(
        platform: OtaPlatform.windows,
        pin: 'c' * 64,
        winInstall: true,
      );
      await stage();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'prepareWindowsInstall'
            ? 'prepared:17'
            : 'launched';
      });
      expect(
        await controller.installStaged(() => true),
        OtaInstallOutcome.launched,
      );
      expect(calls.map((call) => call.method), [
        'prepareWindowsInstall',
        'launchWindowsInstall',
      ]);
      final args = calls.first.arguments as Map;
      expect(args['sha256'], fixture.digest);
      expect(args['bytes'], fixture.content.length);
      expect(args['publisherSha256'], 'c' * 64);
      expect(args['build'], 60);
      expect(args['installedBuild'], 59);
      expect(calls.last.arguments, '17');
      expect(controller.phase, OtaPhase.idle);
      expect(controller.canInstall, isFalse);
      expect(controller.hasStagedArtifact, isTrue);
      await controller.close();
      expect(File(args['path'] as String).existsSync(), isTrue);
    },
  );

  test(
    'Windows workspace change after native preparation prevents launch',
    () async {
      controller = make(
        platform: OtaPlatform.windows,
        pin: 'c' * 64,
        winInstall: true,
      );
      await stage();
      var safe = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'prepareWindowsInstall') {
          safe = false;
          return 'prepared:18';
        }
        return true;
      });
      expect(
        await controller.installStaged(() => safe),
        OtaInstallOutcome.cancelled,
      );
      expect(calls.map((call) => call.method), [
        'prepareWindowsInstall',
        'cancelWindowsInstall',
      ]);
      expect(controller.phase, OtaPhase.staged);
    },
  );

  test(
    'Windows newer signed catalog during preparation prevents launch',
    () async {
      controller = make(
        platform: OtaPlatform.windows,
        pin: 'c' * 64,
        winInstall: true,
      );
      await stage();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'prepareWindowsInstall') {
          final newer = await fixture.sign(
            fixture.payload(build: 61, sequence: 2),
            key,
          );
          await OtaGate(trust, store).evaluate(
            newer,
            now: fixture.now,
            platform: OtaPlatform.windows,
            architecture: OtaArchitecture.x64,
            installedBuild: 59,
            installedVersion: '0.8.2',
          );
          return 'prepared:19';
        }
        return true;
      });
      expect(
        await controller.installStaged(() => true),
        OtaInstallOutcome.notReady,
      );
      expect(calls.map((call) => call.method), [
        'prepareWindowsInstall',
        'cancelWindowsInstall',
      ]);
      expect(controller.phase, OtaPhase.rejected);
      expect(controller.hasStagedArtifact, isFalse);
    },
  );

  test('Windows system cancellation never reports installed', () async {
    controller = make(
      platform: OtaPlatform.windows,
      pin: 'c' * 64,
      winInstall: true,
    );
    await stage();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'prepareWindowsInstall' => 'prepared:20',
        'launchWindowsInstall' => 'cancelled',
        _ => true,
      };
    });
    expect(
      await controller.installStaged(() => true),
      OtaInstallOutcome.cancelled,
    );
    expect(controller.phase, OtaPhase.staged);
    expect(controller.canInstall, isTrue);
  });
}
