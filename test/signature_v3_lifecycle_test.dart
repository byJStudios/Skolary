import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart' show PdfDocument;
import 'package:schul_manager_2/features/excuses/excuse_pdf.dart';
import 'package:schul_manager_2/features/excuses/signature_templates.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_controller.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_store.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_sync.dart';
import 'package:schul_manager_2/features/excuses/signature_vault.dart';

import 'signature_v3_graph_transport_test.dart'
    show GraphFixture, account, identity;
import 'v082_signature_vault_codec_test.dart' show fixturePng;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'complete template lifecycle across two stores, Graph transport and PDF',
    () async {
      final a = await fixturePng(40);
      final b = await fixturePng(80);
      const left = JStudiosSignatureV3Store.fixture(
        account,
        'integration-device-a',
      );
      final right = JStudiosSignatureV3Store.forUser(identity);
      final legacy = JStudiosSignatureVault.forUser(identity);
      await legacy.register(b);
      final cloud = GraphFixture();
      SignatureV3Controller controller(SignatureV3Store store) =>
          SignatureV3Controller(
            store: store,
            openCloud: (_) async => cloud.transport(),
            sessionActive: () => true,
            debounce: const Duration(days: 1),
          );
      final l = controller(left), r = controller(right);
      try {
        await l.syncNow();
        await r.syncNow();
        expect(cloud.raw, isNull);
        final slot = await left.register(a);
        l.localTemplatesChanged();
        await l.syncNow();
        await r.syncNow();
        expect(r.localGeneration, 1);
        expect(await right.readSignature(slot), a);
        final received = SignatureTemplates.automatic
            ? await SignatureTemplates.forUser(identity).read(slot)
            : await right.readSignature(slot);
        expect(received, a);
        final pdf = await JStudiosV074ExcuseDocument(
          fullName: 'Synthetische Testperson',
          schoolClass: 'TEST',
          dateOfBirth: DateTime(2000, 1, 1),
          teachers: 'Test',
          adult: true,
          from: DateTime(2026, 1, 1),
          to: DateTime(2026, 1, 1),
          issued: DateTime(2026, 1, 2),
          reason: 'Synthetischer Test',
          hours: 1,
          minutes: 0,
          attest: false,
          signaturePng: received,
        ).generate();
        expect(String.fromCharCodes(pdf.take(4)), '%PDF');
        expect(PdfDocument.open(pdf).pageCount, 1);
        final second = await left.register(b);
        await right.delete(slot);
        l.localTemplatesChanged();
        r.localTemplatesChanged();
        await l.syncNow();
        await r.syncNow();
        await l.syncNow();
        expect(await left.labels(), [second]);
        expect(await right.readSignature(second), b);
        expect(
          (await left.snapshot()).fingerprint,
          (await right.snapshot()).fingerprint,
        );
        await left.delete(second);
        l.localTemplatesChanged();
        cloud.loseWriteReply = true;
        final before = cloud.writes;
        await l.syncNow();
        expect(l.status, SignatureV3Status.offline);
        expect((await left.read()).pending, isNotNull);
        final restart = controller(left);
        try {
          await restart.syncNow();
          await r.syncNow();
          expect(restart.status, SignatureV3Status.ready);
          expect(cloud.writes, before + 1);
          expect(await right.labels(), isEmpty);
          expect((await left.read()).pending, isNull);
        } finally {
          restart.dispose();
        }
        expect(await legacy.labels(), hasLength(1));
        expect(await legacy.read('Unterschrift 1'), b);
      } finally {
        l.dispose();
        r.dispose();
      }
    },
  );

  test('real store and Graph transport preserve unrelated slots during conflict resolution', () async {
    final a = await fixturePng(40),
        b = await fixturePng(80),
        c = await fixturePng(120);
    const left = JStudiosSignatureV3Store.fixture(account, 'conflict-device-a');
    const right = JStudiosSignatureV3Store.fixture(
      account,
      'conflict-device-b',
    );
    final cloud = GraphFixture();
    final l = SignatureV3Sync(
      store: left,
      transport: cloud.transport(),
      active: () => true,
    );
    final r = SignatureV3Sync(
      store: right,
      transport: cloud.transport(),
      active: () => true,
    );
    try {
      await left.save('A', a);
      await l.synchronize();
      await r.synchronize();
      await left.save('A', b);
      await left.save('L', a);
      await right.save('A', c);
      await right.save('R', b);
      await l.synchronize();
      final review = (await r.synchronize()).review!;
      expect(review.merge.conflicts, ['A']);
      await r.resolve(review, useCloud: false);
      await l.synchronize();
      expect(await left.labels(), ['A', 'L', 'R']);
      expect(await left.readSignature('A'), c);
      expect(await left.readSignature('L'), a);
      expect(await left.readSignature('R'), b);
      expect(
        (await right.snapshot()).fingerprint,
        (await left.snapshot()).fingerprint,
      );
    } finally {
      l.close();
      r.close();
    }
  });
}
