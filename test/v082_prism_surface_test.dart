import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/onboarding/first_run_frame.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';
import 'package:schul_manager_2/shared/design/glass_panel.dart';
import 'package:schul_manager_2/shared/design/glass_theme.dart';
import 'package:schul_manager_2/shared/design/prism_surface.dart';

const rasterKey = ValueKey('prism-real-surfaces');

JStudiosV073GlassTheme palette(int index) {
  final p = JStudiosV075ColorPair.presets[index];
  return JStudiosV073GlassTheme(
    base: p.glass,
    accent: p.accent,
    reflectance: p.reflectance,
    edge: p.edge,
    surface: p.surface,
  );
}

Widget scene(int index, {bool reduced = false, bool hosted = true}) {
  final p = palette(index);
  const scene = RepaintBoundary(
    key: rasterKey,
    child: Scaffold(
      body: Stack(
        children: [
          Positioned(
            left: 20,
            top: 20,
            width: 360,
            height: 140,
            child: JStudiosV072GlassPanel(
              child: Center(
                child: Text(
                  'Static fixture',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            top: 240,
            width: 360,
            height: 120,
            child: JStudiosV065GlassSurface(
              oled: true,
              opacity: .35,
              blur: 0,
              radius: 24,
              child: Center(
                child: Text(
                  'Navigation',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
  return MaterialApp(
    theme: firstRunTheme(p),
    themeAnimationDuration: Duration.zero,
    home: hosted
        ? PrismPaletteHost(palette: p, reduceMotion: reduced, child: scene)
        : scene,
  );
}

Future<Uint8List> raster(WidgetTester tester) async {
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(rasterKey));
  final result = await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return Uint8List.fromList(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
  return result!;
}

int pixel(Uint8List bytes, int x, int y) =>
    ByteData.sublistView(bytes).getUint32(4 * (y * 400 + x));

void main() {
  void viewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
    'actual panel and translucent dock use shared root sweep; endpoints unchanged',
    (tester) async {
      viewport(tester);
      await tester.pumpWidget(scene(0, hosted: false));
      final legacy = await raster(tester);
      await tester.pumpWidget(scene(0));
      final old = await raster(tester);
      expect(old, orderedEquals(legacy));
      await tester.pumpWidget(scene(3, reduced: true));
      final target = await raster(tester);
      await tester.pumpWidget(scene(0, reduced: true));
      await tester.pumpWidget(scene(3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final mid = await raster(tester);
      expect(pixel(old, 45, 50), isNot(pixel(target, 45, 50)));
      expect(pixel(old, 345, 125), isNot(pixel(target, 345, 125)));
      expect(pixel(mid, 45, 50), pixel(target, 45, 50));
      expect(pixel(mid, 345, 125), pixel(old, 345, 125));
      expect(pixel(mid, 330, 300), pixel(old, 330, 300));
      expect(pixel(mid, 5, 200), 0x000000ff);
      await tester.pumpWidget(scene(16));
      expect(await raster(tester), orderedEquals(mid));
      await tester.pumpAndSettle();
      final finish = await raster(tester);
      await tester.pumpWidget(scene(16, hosted: false));
      expect(await raster(tester), orderedEquals(finish));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reduced motion settles actual surfaces immediately', (
    tester,
  ) async {
    viewport(tester);
    await tester.pumpWidget(scene(0));
    await tester.pumpWidget(scene(4));
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpWidget(scene(16, reduced: true));
    final now = await raster(tester);
    await tester.pumpAndSettle();
    expect(await raster(tester), orderedEquals(now));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'accent glyphs share the same root mask while neutral text stays unchanged',
    (tester) async {
      viewport(tester);
      Widget glyphs(int index, {bool reduced = false}) {
        final p = palette(index);
        return MaterialApp(
          theme: firstRunTheme(p),
          themeAnimationDuration: Duration.zero,
          home: PrismPaletteHost(
            palette: p,
            reduceMotion: reduced,
            child: RepaintBoundary(
              key: rasterKey,
              child: Scaffold(
                body: Stack(
                  children: [
                    Positioned(
                      left: 20,
                      top: 20,
                      child: PrismTint(
                        color: p.accent,
                        buildGlyph: (color) =>
                            Icon(Icons.school, size: 40, color: color),
                      ),
                    ),
                    Positioned(
                      left: 290,
                      top: 290,
                      child: PrismTint(
                        color: p.accent,
                        buildGlyph: (color) => Text(
                          'A',
                          style: TextStyle(fontSize: 36, color: color),
                        ),
                      ),
                    ),
                    const Positioned(
                      left: 150,
                      top: 150,
                      child: Text(
                        'X',
                        style: TextStyle(fontSize: 28, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      List<int> region(Uint8List bytes, int x, int y, int w, int h) => [
        for (var row = y; row < y + h; row++)
          ...bytes.sublist((row * 400 + x) * 4, (row * 400 + x + w) * 4),
      ];
      await tester.pumpWidget(glyphs(0));
      final old = await raster(tester);
      await tester.pumpWidget(glyphs(3, reduced: true));
      final target = await raster(tester);
      await tester.pumpWidget(glyphs(0, reduced: true));
      await tester.pumpWidget(glyphs(3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final mid = await raster(tester);
      final oldLeft = region(old, 20, 20, 40, 40);
      final newLeft = region(target, 20, 20, 40, 40);
      final oldRight = region(old, 290, 290, 50, 50);
      final newRight = region(target, 290, 290, 50, 50);
      expect(oldLeft, isNot(orderedEquals(newLeft)));
      expect(oldRight, isNot(orderedEquals(newRight)));
      expect(region(mid, 20, 20, 40, 40), orderedEquals(newLeft));
      expect(region(mid, 290, 290, 50, 50), orderedEquals(oldRight));
      expect(
        region(mid, 150, 150, 50, 50),
        orderedEquals(region(old, 150, 150, 50, 50)),
      );
      await tester.pumpWidget(glyphs(16));
      expect(await raster(tester), orderedEquals(mid));
      await tester.pumpAndSettle();
      final finish = await raster(tester);
      await tester.pumpWidget(glyphs(16, reduced: true));
      expect(await raster(tester), orderedEquals(finish));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'real glass controls preserve focus, text state, and pointer input',
    (tester) async {
      viewport(tester);
      final focus = FocusNode();
      final controller = TextEditingController();
      addTearDown(focus.dispose);
      addTearDown(controller.dispose);
      var taps = 0;
      Widget harness(int index) {
        final p = palette(index);
        return MaterialApp(
          theme: firstRunTheme(p),
          themeAnimationDuration: Duration.zero,
          home: PrismPaletteHost(
            palette: p,
            child: Scaffold(
              body: JStudiosV072GlassPanel(
                child: Column(
                  children: [
                    TextField(focusNode: focus, controller: controller),
                    GestureDetector(
                      onTap: () => taps++,
                      child: JStudiosV072GlassPanel(
                        padding: EdgeInsets.zero,
                        child: const SizedBox(width: 120, height: 60),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(harness(0));
      await tester.enterText(find.byType(TextField), 'synthetic input');
      expect(focus.hasFocus, isTrue);
      final state = tester.state(find.byType(EditableText));
      await tester.pumpWidget(harness(3));
      await tester.pump(const Duration(milliseconds: 260));
      expect(tester.state(find.byType(EditableText)), same(state));
      expect(controller.text, 'synthetic input');
      expect(focus.hasFocus, isTrue);
      expect(find.byType(EditableText), findsOneWidget);
      await tester.tap(find.byType(JStudiosV072GlassPanel).last);
      expect(taps, 1);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
