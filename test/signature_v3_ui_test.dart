import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:schul_manager_2/features/excuses/signature_drawing.dart';
import 'package:schul_manager_2/features/excuses/signature_raster.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/excuse_strings.dart';
import 'package:schul_manager_2/features/excuses/signature_templates.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_store.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_controller.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';

import 'signature_v3_sync_test.dart' show MemoryCloud;
import 'v082_signature_vault_codec_test.dart' show fixturePng;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const user = MicrosoftUser(
    id: 'fixture-user',
    tenantId: 'fixture-tenant',
    email: 'fixture@example.invalid',
    displayName: 'Fixture',
  );
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test(
    'template facade selects one generation, leaving the other intact',
    () async {
      final old = JStudiosSignatureVault.forUser(user);
      final current = JStudiosSignatureV3Store.forUser(user);
      final image = await fixturePng(40);
      await old.register(image);
      final facade = SignatureTemplates.forUser(user);
      expect(
        await facade.labels(),
        hasLength(SignatureTemplates.automatic ? 0 : 1),
      );
      await facade.register(image);
      expect(
        await old.labels(),
        hasLength(SignatureTemplates.automatic ? 1 : 2),
      );
      expect(
        await current.labels(),
        hasLength(SignatureTemplates.automatic ? 1 : 0),
      );
    },
  );
  testWidgets('signature settings only offer manual transfer in legacy mode', (
    tester,
  ) async {
    final store = JStudiosSignatureV3Store.forUser(user);
    final c = SignatureV3Controller(
      store: store,
      openCloud: (_) async => MemoryCloud(),
      sessionActive: () => true,
    );
    final page = JStudiosSignatureSettings(
      user: user,
      language: 'de',
      portal: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SignatureTemplates.automatic
                ? SignatureV3Scope(controller: c, child: page)
                : page,
          ),
        ),
      ),
    );
    await tester.pump();
    final t = ExcuseStrings('de');
    expect(
      find.text(t(ExcuseMessage.signatureCloudAutomatic)),
      SignatureTemplates.automatic ? findsOneWidget : findsNothing,
    );
    expect(
      find.text(t(ExcuseMessage.signatureImportVault)),
      SignatureTemplates.automatic ? findsNothing : findsOneWidget,
    );
    expect(find.text(t(ExcuseMessage.register)), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  for (final viewport in [const Size(390, 844), const Size(1024, 600)]) {
    testWidgets('portal capture opens and cancels at $viewport', (
      tester,
    ) async {
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final facade = SignatureTemplates.forUser(user);
      final c = SignatureV3Controller(
        store: JStudiosSignatureV3Store.forUser(user),
        openCloud: (_) async => MemoryCloud(),
        sessionActive: () => true,
      );
      final t = ExcuseStrings('de');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SignatureV3Scope(
                controller: c,
                child: JStudiosSignatureSettings(
                  user: user,
                  language: 'de',
                  portal: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final register = find.text(t(ExcuseMessage.register));
      await tester.ensureVisible(register);
      await tester.tap(register);
      await tester.pumpAndSettle();
      expect(find.text('1/15'), findsOneWidget);
      expect(
        find.text(
          t(
            SignatureTemplates.automatic
                ? ExcuseMessage.signatureV3RegisterWarning
                : ExcuseMessage.registerWarning,
          ),
        ),
        findsOneWidget,
      );
      final canvas = find.byKey(const ValueKey('jstudios-signature-canvas'));
      await tester.ensureVisible(canvas);
      final r = tester.getRect(canvas);
      final gesture = await tester.startGesture(
        r.topLeft + Offset(r.width * .15, r.height * .4),
      );
      await gesture.moveTo(r.topLeft + Offset(r.width * .8, r.height * .6));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip(t(ExcuseMessage.cancel)));
      await tester.pumpAndSettle();
      expect(register, findsOneWidget);
      expect(await facade.labels(), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }

  testWidgets(
    'open capture tracks a full synced vault without losing the draft',
    (tester) async {
      if (!SignatureTemplates.automatic) return;
      tester.view.physicalSize = const Size(1024, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = JStudiosSignatureV3Store.forUser(user);
      final image = await tester.runAsync(() => fixturePng(40));
      await tester.runAsync(() async {
        for (var i = 0; i < 14; i++) {
          await store.register(image!);
        }
      });
      final c = SignatureV3Controller(
        store: store,
        openCloud: (_) async => MemoryCloud(),
        sessionActive: () => true,
        debounce: const Duration(days: 1),
      );
      final t = ExcuseStrings('de');
      await tester.pumpWidget(
        SignatureV3Scope(
          controller: c,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: JStudiosSignatureSettings(
                  user: user,
                  language: 'de',
                  portal: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final register = find.text(t(ExcuseMessage.register));
      await tester.ensureVisible(register);
      await tester.tap(register);
      await tester.pumpAndSettle();
      final canvas = find.byKey(const ValueKey('jstudios-signature-canvas'));
      await tester.ensureVisible(canvas);
      final r = tester.getRect(canvas);
      final gesture = await tester.startGesture(
        r.topLeft + Offset(r.width * .15, r.height * .4),
      );
      await gesture.moveTo(r.topLeft + Offset(r.width * .8, r.height * .6));
      await gesture.up();
      await tester.pumpAndSettle();
      final pad = tester.state<JStudiosSignaturePadState>(
        find.byType(JStudiosSignaturePad),
      );
      final before = await tester.runAsync(() => pad.asPng());
      expect(before, isNotNull);
      await tester.runAsync(() => store.register(image!));
      c.localTemplatesChanged();
      await tester.pumpAndSettle();
      final save = find.widgetWithText(
        TextButton,
        t(ExcuseMessage.saveTemplate),
      );
      expect(tester.widget<TextButton>(save).onPressed, isNull);
      expect(find.text('15/15'), findsOneWidget);
      expect(await tester.runAsync(() => pad.asPng()), before);
      await tester.runAsync(() => store.delete('Unterschrift 15'));
      c.localTemplatesChanged();
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(save).onPressed, isNotNull);
      expect(await tester.runAsync(() => pad.asPng()), before);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );
  testWidgets(
    'repair workflow preserves other slots and cancels next capture',
    (tester) async {
      if (!SignatureTemplates.automatic) return;
      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = JStudiosSignatureV3Store.forUser(user);
      final clean = SignatureRaster.encode(
        SignatureDrawing()
          ..startStroke(const Offset(20, 30))
          ..extendStroke(const Offset(600, 140)),
      )!;
      final bitmap = img.Image(width: 680, height: 200, numChannels: 3);
      img.fill(bitmap, color: img.ColorRgb8(0, 0, 0));
      final bad = Uint8List.fromList(img.encodePng(bitmap));
      await tester.runAsync(() async {
        await store.register(clean);
        await store.register(bad);
        await store.register(bad);
      });
      var loads = 0;
      final t = ExcuseStrings('de');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: JStudiosSignatureSettings(
                user: user,
                language: 'de',
                portal: true,
                onCount: (_) => loads++,
              ),
            ),
          ),
        ),
      );
      final repair = find.byKey(const ValueKey('signature-repair-all'));
      // Native PNG inspection completes on a real isolate, outside fake time.
      for (var i = 0; i < 200 && repair.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(repair, findsOneWidget);
      expect(
        find.byKey(const ValueKey('signature-repair-Unterschrift 1')),
        findsNothing,
      );
      await tester.ensureVisible(repair);
      await tester.tap(repair);
      await tester.pumpAndSettle();
      final canvas = find.byKey(const ValueKey('jstudios-signature-canvas'));
      await tester.ensureVisible(canvas);
      final r = tester.getRect(canvas);
      final gesture = await tester.startGesture(
        r.topLeft + Offset(r.width * .15, r.height * .4),
      );
      await gesture.moveTo(r.topLeft + Offset(r.width * .8, r.height * .6));
      await gesture.up();
      await tester.pumpAndSettle();
      final save = find.widgetWithText(
        TextButton,
        t(ExcuseMessage.saveTemplate),
      );
      await tester.runAsync(() async {
        await tester.tap(save);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      final after = await tester.runAsync(store.snapshot);
      expect(after!.bytes('Unterschrift 1'), clean);
      expect(
        SignatureRaster.isSuspicious(after.bytes('Unterschrift 2')),
        isFalse,
      );
      expect(after.bytes('Unterschrift 3'), bad);
      final beforeCancel = loads;
      await tester.tap(find.byTooltip(t(ExcuseMessage.cancel)));
      for (var i = 0; i < 200 && loads == beforeCancel; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(loads, greaterThan(beforeCancel));
      await tester.pumpAndSettle();
      expect(
        (await tester.runAsync(store.snapshot))!.fingerprint,
        after.fingerprint,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
