import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:schul_manager_2/core/app_version.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_native_controller.dart';
import 'package:schul_manager_2/core/updates/ota_native_service.dart';

import 'ota_manifest_test.dart' as fixture;
import 'ota_native_transport_test.dart' show Client, response;

void main() {
  late Directory root;
  late KeyPair key;
  late String public;
  late OtaNativeConfiguration config;
  late String catalog;
  late String nextCatalog;
  late int network;
  late DateTime now;
  late List<OtaNativeSession> sessions;
  setUpAll(() async {
    sqfliteFfiInit();
    key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    public = fixture.b64(
      (await key.extractPublicKey() as SimplePublicKey).bytes,
    );
    nextCatalog = await fixture.sign(
      fixture.payload(
        build: int.parse(JStudiosAppVersion.build) + 1,
        version: JStudiosAppVersion.name,
      ),
      key,
    );
  });
  OtaNativeConfiguration? parse({
    String? pin,
    String origin = fixture.origin,
    String channel = 'pilot',
    Abi abi = Abi.windowsX64,
    String keyId = 'fixture',
  }) => OtaNativeConfiguration.parse(
    channel: channel,
    origin: origin,
    webOrigin: fixture.webOrigin,
    keyId: keyId,
    publicKey: pin ?? public,
    abi: abi,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ota-service-test-');
    config = parse()!;
    catalog = nextCatalog;
    network = 0;
    now = fixture.now;
    sessions = [];
  });
  tearDown(() async {
    for (final s in sessions) {
      await s.close();
    }
    await root.delete(recursive: true);
  });

  Future<OtaNativeSession> open() async {
    final session = await OtaNativeSession.open(
      config,
      supportDirectory: root,
      databaseFactory: databaseFactoryFfi,
      clock: () => now,
      clientFactory: () => Client((req) async {
        network++;
        if (req.url.path.endsWith('/manifest.json')) {
          return response(utf8.encode(catalog));
        }
        return response(
          fixture.content,
          headers: {'content-type': 'application/octet-stream'},
        );
      }),
    );
    sessions.add(session);
    return session;
  }

  test(
    'explicit trust configuration rejects malformed and unsupported targets',
    () {
      expect(parse()!.platform, OtaPlatform.windows);
      expect(parse(abi: Abi.androidArm64)!.architecture, OtaArchitecture.arm64);
      expect(parse(channel: 'unknown'), isNull);
      expect(parse(origin: 'http://updates.example.invalid'), isNull);
      expect(parse(origin: 'https://updates.example.invalid/'), isNull);
      expect(parse(pin: 'x'), isNull);
      expect(parse(pin: fixture.b64(List.filled(32, 0))), isNull);
      expect(parse(keyId: '../key'), isNull);
      expect(parse(abi: Abi.linuxX64), isNull);
    },
  );

  test('isolated app support store persists watermark across reopen', () async {
    final first = await open();
    expect(network, 0);
    await first.controller.check();
    expect(first.controller.phase, OtaPhase.available);
    await first.controller.download();
    expect(first.controller.phase, OtaPhase.staged);
    await first.close();
    expect(
      await Directory('${root.path}/skolary_updates_v1/staging')
          .list()
          .toList(),
      isEmpty,
    );
    final second = await open();
    expect(
      await second.controller.transport.gate.store.read(OtaChannel.pilot),
      isNotNull,
    );
    expect(second.controller.phase, OtaPhase.idle);
    await second.controller.check();
    expect(second.controller.phase, OtaPhase.available);
  });

  test('installed build is current and never offered for reinstall', () async {
    catalog = await fixture.sign(
      fixture.payload(
        build: int.parse(JStudiosAppVersion.build),
        version: JStudiosAppVersion.name,
      ),
      key,
    );
    final session = await open();
    await session.controller.check();
    expect(session.controller.phase, OtaPhase.current);
  });

  test('refuses existing non-directory update root', () async {
    final file = File('${root.path}/skolary_updates_v1');
    await file.writeAsString('unrelated data');
    await expectLater(open(), throwsStateError);
    expect(await file.readAsString(), 'unrelated data');
    expect(network, 0);
  });
  test(
    'same day restart restores verified offer without any network request',
    () async {
      final first = await open();
      await first.controller.check();
      expect(network, 1);
      expect(first.controller.phase, OtaPhase.available);
      await first.close();
      final second = await open();
      expect(await second.controller.restoreDailyCheck(), isTrue);
      expect(second.controller.phase, OtaPhase.available);
      expect(
        second.controller.manifest!.build,
        int.parse(JStudiosAppVersion.build) + 1,
      );
      expect(network, 1);
      // An explicit check remains available and always uses the network.
      await second.controller.check();
      expect(network, 2);
      await second.close();
      now = now.add(const Duration(days: 1));
      final nextDay = await open();
      expect(await nextDay.controller.restoreDailyCheck(), isFalse);
      expect(network, 2);
      await nextDay.controller.check();
      expect(network, 3);
    },
  );

  test(
    'corrupt persisted envelope never authorizes or suppresses a real check',
    () async {
      final first = await open();
      await first.controller.check();
      final dbPath =
          '${root.path}/skolary_updates_v1/skolary_ota_watermark_v1.sqlite';
      await first.close();
      final db = await databaseFactoryFfi.openDatabase(dbPath);
      try {
        await db.update('ota_daily_catalogs', {'envelope': '{}'});
      } finally {
        await db.close();
      }
      final second = await open();
      expect(await second.controller.restoreDailyCheck(), isFalse);
      expect(second.controller.phase, OtaPhase.idle);
      expect(network, 1);
      await second.controller.check();
      expect(second.controller.phase, OtaPhase.available);
      expect(network, 2);
    },
  );
}
