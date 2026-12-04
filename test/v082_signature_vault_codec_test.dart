import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:schul_manager_2/features/excuses/signature_vault_codec.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';

Future<Uint8List> fixturePng(double y, {int scale = 1}) async {
  final recorder = ui.PictureRecorder();
  (ui.Canvas(recorder)..scale(scale.toDouble())).drawLine(
    ui.Offset(30, y),
    ui.Offset(640, y + 5),
    ui.Paint()
      ..color = const ui.Color(0xff245fa8)
      ..strokeWidth = 3,
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(680 * scale, 200 * scale);
    try {
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
          .asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List a, b, c;
  setUpAll(() async {
    a = await fixturePng(40);
    b = await fixturePng(80);
    c = await fixturePng(120);
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'encrypted vault only opens with matching account and password',
    () async {
      const password = 'fixture-only-vault-password';
      const scope = 'fixture_tenant_user';
      final snapshot = SignatureVaultSnapshot.fromBytes(scope, {
        'Fixture label': a,
      });
      final codec = SignatureVaultCodec();
      final bytes = await codec.encode(snapshot, password);
      final raw = utf8.decode(bytes);
      expect(raw, isNot(contains(scope)));
      expect(raw, isNot(contains('Fixture label')));
      expect(raw, isNot(contains(base64Encode(a))));
      final opened = await codec.decode(bytes, scope, password);
      expect(opened.fingerprint, snapshot.fingerprint);
      expect(opened.bytes('Fixture label'), a);
      await expectLater(
        codec.decode(bytes, 'fixture_other', password),
        throwsFormatException,
      );
      await expectLater(
        codec.decode(bytes, scope, 'wrong-fixture-password'),
        throwsFormatException,
      );
      final tampered = jsonDecode(raw) as Map<String, dynamic>;
      final tag = base64Decode(tampered['tag'] as String);
      tag[0] ^= 1;
      tampered['tag'] = base64Encode(tag);
      await expectLater(
        codec.decode(
          Uint8List.fromList(utf8.encode(jsonEncode(tampered))),
          scope,
          password,
        ),
        throwsFormatException,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('transfer merges distinct content, preserves existing labels and enforces 15 slots', () {
    final local = SignatureVaultSnapshot.fromBytes('same', {
      'Unterschrift 1': a,
    });
    final remote = SignatureVaultSnapshot.fromBytes('same', {
      'Unterschrift 1': b,
      'Unterschrift 3': a,
    });
    final plan = SignatureTransferReview.compare(local, remote);
    expect(plan.duplicates, 1);
    expect(plan.additions, {'Unterschrift 2': base64Encode(b)});
    expect(
      () => SignatureTransferReview.compare(
        local,
        SignatureVaultSnapshot.fromBytes('other', {'a': a}),
      ),
      throwsFormatException,
    );
    final full = SignatureVaultSnapshot.fromBytes('same', {
      for (var i = 1; i <= 15; i++) 'Unterschrift $i': a,
    });
    expect(
      () => SignatureTransferReview.compare(full, remote),
      throwsFormatException,
    );
    final invalid = Uint8List.fromList(a);
    invalid[19] = 0;
    expect(
      () => SignatureVaultSnapshot.fromBytes('same', {'bad': invalid}),
      throwsFormatException,
    );
  });

  test('vault import is additive, rejects stale preview and rolls back cancelled commit', () async {
    const vault = JStudiosSignatureVault('fixture');
    await vault.register(a);
    final local = await vault.snapshot();
    final remote = SignatureVaultSnapshot.fromBytes('fixture', {
      'Unterschrift 1': b,
    });
    final plan = SignatureTransferReview.compare(local, remote);
    var checks = 0;
    await expectLater(
      vault.importReviewed(plan, active: () => ++checks < 4),
      throwsStateError,
    );
    expect((await vault.snapshot()).fingerprint, local.fingerprint);
    expect(await vault.read('Unterschrift 2'), isNull);
    expect(await vault.importReviewed(plan), 1);
    expect(await vault.read('Unterschrift 1'), a);
    expect(await vault.read('Unterschrift 2'), b);
    await expectLater(vault.importReviewed(plan), throwsStateError);
    final repeated = SignatureTransferReview.compare(
      await vault.snapshot(),
      remote,
    );
    expect(await vault.importReviewed(repeated), 0);
    await Future.wait([vault.register(c), vault.register(a)]);
    expect(await vault.labels(), hasLength(4));
    expect(await const JStudiosSignatureVault('other').labels(), isEmpty);
  });
}
