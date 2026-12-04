import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:schul_manager_2/domain/signature_cloud_protocol.dart';
import 'package:schul_manager_2/features/excuses/signature_cloud_sync.dart';
import 'package:schul_manager_2/features/excuses/signature_vault.dart';
import 'package:schul_manager_2/features/excuses/signature_portal.dart';

import 'v082_signature_vault_codec_test.dart' show fixturePng;

class FakeCloud implements SignatureCloudTransport {
  final history = <SignatureCloudHead>[];
  bool loseReply = false;
  Future<void> Function()? afterPublish;
  @override
  Future<SignatureCloudHead?> readHead({SignatureSyncMarker? previous}) async {
    if (previous != null &&
        (previous.revision > history.length ||
            history[previous.revision - 1].digest != previous.digest)) {
      throw StateError('History changed');
    }
    return history.isEmpty ? null : history.last;
  }

  @override
  Future<SignatureCloudHead> publish(
    SignatureCloudHead? expected,
    String encrypted,
  ) async {
    final head = await readHead();
    if (head?.digest != expected?.digest ||
        head?.revision != expected?.revision) {
      throw StateError('Concurrent publication');
    }
    final next = SignatureCloudHead(history.length + 1, encrypted);
    history.add(next);
    await afterPublish?.call();
    if (loseReply) {
      loseReply = false;
      throw StateError('Lost response');
    }
    return next;
  }

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const password = 'fixture-password-only';
  const account = 'tenant_user';
  const a = JStudiosSignatureVault.fixture(account, 'device-a');
  const b = JStudiosSignatureVault.fixture(account, 'device-b');
  late Uint8List first, second, third;
  late FakeCloud cloud;
  late SignatureCloudSync sa, sb;
  setUpAll(() async {
    first = await fixturePng(40);
    second = await fixturePng(80);
    third = await fixturePng(120);
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    cloud = FakeCloud();
    sa = SignatureCloudSync(vault: a, transport: cloud, active: () => true);
    sb = SignatureCloudSync(vault: b, transport: cloud, active: () => true);
  });

  test('legacy signatures stay isolated from the empty v2 vault', () async {
    const store = FlutterSecureStorage();
    await store.write(
      key: 'jstudios.signature.index.$account',
      value: '["Unterschrift 1"]',
    );
    await store.write(
      key: 'jstudios.signature.$account.Unterschrift 1',
      value: base64Encode(first),
    );
    expect(await const JStudiosSignatureVault(account).labels(), isEmpty);
    expect(
      await store.read(key: 'jstudios.signature.$account.Unterschrift 1'),
      base64Encode(first),
    );
  });

  test('portal accepts only the dedicated entry', () {
    expect(
      SignaturePortal.requested(
        Uri.parse('https://example.test/private-preview/?view=signatures'),
      ),
      isTrue,
    );
    expect(
      SignaturePortal.requested(
        Uri.parse('https://example.test/private-preview/'),
      ),
      isFalse,
    );
    expect(
      SignaturePortal.requested(
        Uri.parse('https://example.test/other/?view=signatures'),
      ),
      isFalse,
    );
  });

  test('two devices synchronize registration and deletion', () async {
    await expectLater(
      sa.synchronize(password, allowCreate: false),
      throwsStateError,
    );
    expect(cloud.history, isEmpty);
    await a.register(first);
    expect((await sa.synchronize(password, allowCreate: true)).revision, 1);
    expect(
      (await sb.synchronize(password, allowCreate: false)).localChanged,
      isTrue,
    );
    expect(await b.read('Unterschrift 1'), first);
    await a.register(second);
    expect((await sa.synchronize(password, allowCreate: false)).revision, 2);
    await sb.synchronize(password, allowCreate: false);
    expect(await b.read('Unterschrift 2'), second);
    await a.delete('Unterschrift 1');
    await sa.synchronize(password, allowCreate: false);
    await sb.synchronize(password, allowCreate: false);
    expect(await b.labels(), ['Unterschrift 2']);
    expect((await b.snapshot()).fingerprint, (await a.snapshot()).fingerprint);
    expect(cloud.history, hasLength(3));
    expect(cloud.history.last.encrypted, isNot(contains(base64Encode(second))));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('concurrent changes require an explicit reviewed choice', () async {
    await a.register(first);
    await sa.synchronize(password, allowCreate: true);
    await sb.synchronize(password, allowCreate: false);
    await a.register(second);
    await b.register(third);
    await sa.synchronize(password, allowCreate: false);
    final conflict = (await sb.synchronize(
      password,
      allowCreate: false,
    )).conflict!;
    expect(await b.read('Unterschrift 2'), third);
    expect(cloud.history, hasLength(2));
    await a.delete('Unterschrift 1');
    await sa.synchronize(password, allowCreate: false);
    await expectLater(
      sb.resolve(conflict, password, useCloud: true),
      throwsStateError,
    );
    final fresh = (await sb.synchronize(
      password,
      allowCreate: false,
    )).conflict!;
    await sb.resolve(fresh, password, useCloud: true);
    expect(await b.labels(), ['Unterschrift 2']);
    expect(await b.read('Unterschrift 2'), second);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'lost upload response and local edit during publication are recoverable',
    () async {
      await a.register(first);
      cloud.loseReply = true;
      await expectLater(
        sa.synchronize(password, allowCreate: true),
        throwsStateError,
      );
      expect((await a.record()).marker, isNull);
      expect((await sa.synchronize(password, allowCreate: false)).revision, 1);
      expect(cloud.history, hasLength(1));
      await a.register(second);
      cloud.afterPublish = () async {
        cloud.afterPublish = null;
        await a.register(third);
      };
      await sa.synchronize(password, allowCreate: false);
      expect(await a.labels(), hasLength(3));
      await sa.synchronize(password, allowCreate: false);
      await sb.synchronize(password, allowCreate: false);
      expect(await b.labels(), hasLength(3));
      expect(cloud.history, hasLength(3));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('wrong password/account and replay never install or publish', () async {
    await a.register(first);
    await sa.synchronize(password, allowCreate: true);
    await expectLater(
      sb.synchronize('incorrect-password', allowCreate: false),
      throwsFormatException,
    );
    expect(await b.labels(), isEmpty);
    final codec = SignatureCloudCodec();
    await expectLater(
      codec.decode(cloud.history.first, 'another_account', password),
      throwsFormatException,
    );
    await expectLater(
      codec.decode(
        SignatureCloudHead(2, cloud.history.first.encrypted),
        account,
        password,
      ),
      throwsFormatException,
    );
    expect(cloud.history, hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
