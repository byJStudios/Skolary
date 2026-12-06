import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:schul_manager_2/features/excuses/signature_templates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/features/excuses/signature_drawing.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';

void main() {
  SignatureDrawing line() => SignatureDrawing()
    ..beginEdit()
    ..startStroke(const Offset(20, 100))
    ..extendStroke(const Offset(660, 100));

  test('stroke eraser hits sparse line, not merely sampled points', () {
    final d = line();
    d.beginEdit();
    d.erase(
      const Offset(340, 20),
      const Offset(340, 180),
      17,
      SignatureTool.strokeEraser,
    );
    expect(d.isBlank, isTrue);
    d.undo();
    expect(d.strokes.single.length, 2);
    d.redo();
    expect(d.isBlank, isTrue);
  });

  test('radius eraser splits sparse stroke and preserves outer ends', () {
    final d = line();
    d.beginEdit();
    d.erase(
      const Offset(340, 20),
      const Offset(340, 180),
      17,
      SignatureTool.radiusEraser,
    );
    expect(d.strokes.length, 2);
    expect(d.strokes.first.first, const Offset(20, 100));
    expect(d.strokes.last.last, const Offset(660, 100));
    expect(d.strokes.first.last.dx, lessThan(324));
    expect(d.strokes.last.first.dx, greaterThan(356));
    d.undo();
    expect(d.strokes.single.length, 2);
    d.redo();
    expect(d.strokes.length, 2);
  });

  test('copied fullscreen draft cannot modify original; dots erase', () {
    final d = line();
    final clone = d.copy();
    clone.beginEdit();
    clone.startStroke(const Offset(40, 40));
    clone.erase(
      const Offset(40, 40),
      const Offset(40, 40),
      5,
      SignatureTool.radiusEraser,
    );
    expect(clone.strokes, d.strokes);
    clone.clear();
    expect(d.isBlank, isFalse);
  });

  testWidgets(
    'resize preserves raster; fullscreen cancel and apply are isolated',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey<JStudiosSignaturePadState>();
      final width = ValueNotifier<double>(340);
      addTearDown(width.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ValueListenableBuilder<double>(
                valueListenable: width,
                builder: (_, w, child) => SizedBox(width: w, child: child),
                child: JStudiosSignaturePad(key: key),
              ),
            ),
          ),
        ),
      );
      final canvas = find.byKey(const ValueKey('jstudios-signature-canvas'));
      Future<void> draw() async {
        final r = tester.getRect(canvas);
        final g = await tester.startGesture(
          r.topLeft + Offset(r.width * .15, r.height * .4),
        );
        await g.moveTo(r.topLeft + Offset(r.width * .8, r.height * .6));
        await g.up();
        await tester.pump();
      }

      await draw();
      final before = await tester.runAsync(
        () => key.currentState!.asPng().timeout(const Duration(seconds: 15)),
      );
      expect(before, isNotNull);
      width.value = 600;
      await tester.pumpAndSettle();
      final resized = await tester.runAsync(
        () => key.currentState!.asPng().timeout(const Duration(seconds: 15)),
      );
      expect(resized, before);
      final expand = find.byKey(const ValueKey('signature-expand'));
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('signature-tool-strokeEraser')),
      );
      await tester.pumpAndSettle();
      final r = tester.getRect(canvas);
      await tester.tapAt(r.center);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('signature-fullscreen-cancel')),
      );
      await tester.pumpAndSettle();
      expect(key.currentState!.isBlank, isFalse);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('signature-tool-strokeEraser')),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getRect(canvas).center);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('signature-fullscreen-apply')),
      );
      await tester.pumpAndSettle();
      expect(key.currentState!.isBlank, isTrue);
      await tester.tap(find.byKey(const ValueKey('signature-undo')));
      await tester.pumpAndSettle();
      expect(key.currentState!.isBlank, isFalse);
      // A history-only fullscreen edit must be applied too.
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('signature-redo')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('signature-fullscreen-apply')),
      );
      await tester.pumpAndSettle();
      expect(key.currentState!.isBlank, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'signature presentation ordering is numeric without changing labels',
    () {
      final values = [
        'Unterschrift 10',
        'Unterschrift 2',
        'Custom',
        'Unterschrift 1',
        'Unterschrift 15',
      ];
      values.sort(SignatureTemplates.compareLabels);
      expect(values, [
        'Unterschrift 1',
        'Unterschrift 2',
        'Unterschrift 10',
        'Unterschrift 15',
        'Custom',
      ]);
    },
  );

  testWidgets(
    'visible fullscreen canvas accepts mouse input and print raster',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey<JStudiosSignaturePadState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 1000,
                child: JStudiosSignaturePad(
                  key: key,
                  fullscreen: true,
                  height: 650,
                ),
              ),
            ),
          ),
        ),
      );
      final canvas = find.byKey(const ValueKey('jstudios-signature-canvas'));
      final rect = tester.getRect(canvas);
      expect(rect.width / rect.height, closeTo(3.4, .001));
      expect(rect.width, closeTo(1000, 1));
      final g = await tester.startGesture(
        rect.topLeft + Offset(10, 10),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveTo(rect.bottomRight - const Offset(10, 10));
      await g.up();
      await tester.pump();
      expect(key.currentState!.isBlank, isFalse);
      final bytes = await tester.runAsync(
        () => key.currentState!
            .asPng(scale: 3)
            .timeout(const Duration(seconds: 15)),
      );
      final header = ByteData.sublistView(bytes!);
      expect(header.getUint32(16), 2040);
      expect(header.getUint32(20), 600);
      final legacy = await tester.runAsync(
        () => key.currentState!.asPng().timeout(const Duration(seconds: 15)),
      );
      final oldHeader = ByteData.sublistView(legacy!);
      expect(oldHeader.getUint32(16), 680);
      expect(oldHeader.getUint32(20), 200);
      const hdWrites = bool.fromEnvironment('SKOLARY_SIGNATURE_HD_WRITE');
      expect(SignatureTemplates.highResolutionWrites, hdWrites);
      final configured = await tester.runAsync(
        () => key.currentState!
            .asPng(scale: SignatureTemplates.rasterScale)
            .timeout(const Duration(seconds: 15)),
      );
      final configuredHeader = ByteData.sublistView(configured!);
      expect(configuredHeader.getUint32(16), hdWrites ? 2040 : 680);
      expect(configuredHeader.getUint32(20), hdWrites ? 600 : 200);
      expect(tester.takeException(), isNull);
    },
  );
}
