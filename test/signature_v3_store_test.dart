import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_store.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_sync.dart';
import 'package:schul_manager_2/features/excuses/signature_vault.dart';

import 'v082_signature_vault_codec_test.dart' show fixturePng;
import 'signature_v3_sync_test.dart' show MemoryCloud;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const account = 'fixture-tenant_fixture-user';
  const store = JStudiosSignatureV3Store(account);
  const old = JStudiosSignatureVault(account);
  late Uint8List a, b;
  setUpAll(() async {
    a = await fixturePng(40);
    b = await fixturePng(80);
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'fresh v3 generation leaves v1, v2 and old unlock entirely unchanged',
    () async {
      const storage = FlutterSecureStorage();
      await storage.write(
        key: 'jstudios.signature.index.$account',
        value: '["Unterschrift 1"]',
      );
      await storage.write(
        key: 'jstudios.signature.$account.Unterschrift 1',
        value: base64Encode(a),
      );
      await old.register(a);
      await old.rememberPassword('synthetic-legacy-only');
      final before = await storage.readAll();
      expect(await store.labels(), isEmpty);
      await store.register(b);
      await store.delete('Unterschrift 1');
      final after = await storage.readAll();
      for (final entry in before.entries) {
        expect(after[entry.key], entry.value);
      }
      expect(await old.read('Unterschrift 1'), a);
      expect(await store.labels(), isEmpty);
    },
  );

  test(
    'concurrent registration respects 15 slots and account isolation',
    () async {
      final slots = await Future.wait(
        List.generate(15, (_) => store.register(a)),
      );
      expect(slots.toSet(), hasLength(15));
      expect(await store.labels(), hasLength(15));
      await expectLater(store.register(b), throwsStateError);
      const other = JStudiosSignatureV3Store('other-tenant_other-user');
      expect(await other.labels(), isEmpty);
      await other.register(b);
      expect(await store.readSignature('Unterschrift 1'), a);
      expect(await other.readSignature('Unterschrift 1'), b);
    },
  );

  test(
    'mixed legacy and HD templates preserve exact bytes through sync',
    () async {
      final hd = await fixturePng(90, scale: 3);
      await store.register(a);
      await store.register(hd);
      final before = await store.snapshot();
      expect(before.bytes('Unterschrift 1'), a);
      expect(before.bytes('Unterschrift 2'), hd);
      final cloud = MemoryCloud();
      final engine = SignatureV3Sync(
        store: store,
        transport: cloud,
        active: () => true,
      );
      await engine.synchronize();
      final readback = await store.snapshot();
      expect(readback.fingerprint, before.fingerprint);
      expect(readback.bytes('Unterschrift 1'), a);
      expect(readback.bytes('Unterschrift 2'), hd);
      final unsupported = Uint8List.fromList(hd);
      ByteData.sublistView(unsupported).setUint32(16, 9999);
      await expectLater(
        store.save('invalid', unsupported),
        throwsFormatException,
      );
      expect((await store.snapshot()).fingerprint, before.fingerprint);
    },
  );

  test(
    'reviewed replacement at capacity is atomic and syncs exact bytes',
    () async {
      final slots = await Future.wait(
        List.generate(15, (_) => store.register(a)),
      );
      final before = await store.snapshot();
      final digest = SignatureV3Document.fingerprints(before)[slots.first]!;
      await expectLater(
        store.replace(
          slots.first,
          b,
          expectedDigest: digest,
          active: () => false,
        ),
        throwsStateError,
      );
      expect((await store.snapshot()).fingerprint, before.fingerprint);
      await store.replace(slots.first, b, expectedDigest: digest);
      await expectLater(
        store.replace(slots.first, a, expectedDigest: digest),
        throwsStateError,
      );
      final after = await store.snapshot();
      expect(after.bytes(slots.first), b);
      for (final slot in slots.skip(1)) {
        expect(after.bytes(slot), a);
      }
      final cloud = MemoryCloud();
      await SignatureV3Sync(
        store: store,
        transport: cloud,
        active: () => true,
      ).synchronize();
      const deviceB = JStudiosSignatureV3Store.fixture(
        account,
        'repair-device-b',
      );
      await SignatureV3Sync(
        store: deviceB,
        transport: cloud,
        active: () => true,
      ).synchronize();
      expect((await deviceB.snapshot()).fingerprint, after.fingerprint);
    },
  );

  test('reviewed deletion cannot remove a replaced slot', () async {
    final label = await store.register(a);
    final expected = SignatureV3Document.fingerprints(
      await store.snapshot(),
    )[label]!;
    await store.delete(label);
    expect(await store.register(b), label);
    await expectLater(
      store.delete(label, expectedDigest: expected),
      throwsStateError,
    );
    expect(await store.readSignature(label), b);
    final actual = SignatureV3Document.fingerprints(
      await store.snapshot(),
    )[label]!;
    await store.delete(label, expectedDigest: actual);
    expect(await store.labels(), isEmpty);
  });

  test('stale or inactive commit cannot overwrite a local edit', () async {
    await store.register(a);
    final before = await store.read();
    await store.register(b);
    await expectLater(
      store.accept(before, before, active: () => true),
      throwsStateError,
    );
    final current = await store.read();
    await expectLater(
      store.accept(current, before, active: () => false),
      throwsStateError,
    );
    expect(await store.labels(), hasLength(2));
  });

  test(
    'invalid images and malformed v3 record fail without replacing data',
    () async {
      await store.register(a);
      await expectLater(
        store.save('invalid', Uint8List(45)),
        throwsFormatException,
      );
      expect(await store.labels(), ['Unterschrift 1']);
      const storage = FlutterSecureStorage();
      const key = 'jstudios.signature.v3.record.$account';
      await storage.write(key: key, value: '{"version":2}');
      await expectLater(store.read(), throwsFormatException);
      expect(await storage.read(key: key), '{"version":2}');
    },
  );

  test(
    'durable pending publication survives new store and engine instances',
    () async {
      final cloud = MemoryCloud();
      final first = SignatureV3Sync(
        store: store,
        transport: cloud,
        active: () => true,
      );
      await store.register(a);
      cloud.lostReply = true;
      await expectLater(first.synchronize(), throwsStateError);
      expect((await store.read()).pending, isNotNull);
      const reopened = JStudiosSignatureV3Store(account);
      await reopened.delete('Unterschrift 1');
      final second = SignatureV3Sync(
        store: reopened,
        transport: cloud,
        active: () => true,
      );
      await second.synchronize();
      expect(await reopened.labels(), isEmpty);
      expect((await reopened.read()).pending, isNull);
      await second.synchronize();
      const deviceB = JStudiosSignatureV3Store.fixture(
        account,
        'fixture-device-b',
      );
      await SignatureV3Sync(
        store: deviceB,
        transport: cloud,
        active: () => true,
      ).synchronize();
      expect(await deviceB.labels(), isEmpty);
    },
  );

  test('account scope checked before installing cloud snapshot', () async {
    final cloud = MemoryCloud();
    const other = JStudiosSignatureV3Store('other-tenant_other-user');
    await other.register(a);
    await SignatureV3Sync(
      store: other,
      transport: cloud,
      active: () => true,
    ).synchronize();
    await expectLater(
      SignatureV3Sync(
        store: store,
        transport: cloud,
        active: () => true,
      ).synchronize(),
      throwsFormatException,
    );
    expect(await store.labels(), isEmpty);
  });
}
