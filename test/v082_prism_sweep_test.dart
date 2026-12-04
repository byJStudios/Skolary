import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';
import 'package:schul_manager_2/shared/design/glass_theme.dart';
import 'package:schul_manager_2/shared/design/prism_sweep.dart';

const _width = 350;
const _height = 200;

JStudiosV073GlassTheme _palette(int index) {
  final p = JStudiosV075ColorPair.presets[index];
  return JStudiosV073GlassTheme(
    base: p.glass,
    accent: p.accent,
    reflectance: p.reflectance,
    edge: p.edge,
    surface: p.surface,
  );
}

Widget _preview(int index, {bool reduced = false}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: _width.toDouble(),
        child: PrismDesignPreview(
          palette: _palette(index),
          name: JStudiosV075ColorPair.presets[index].name,
          language: 'en',
          reduceMotion: reduced,
        ),
      ),
    ),
  ),
);

Future<Uint8List> _raster(WidgetTester tester) async {
  final painter = tester
      .widget<CustomPaint>(find.byKey(const ValueKey('prism-preview-paint')))
      .painter!;
  final result = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), const Size(_width * 1.0, _height * 1.0));
    final picture = recorder.endRecording();
    final image = await picture.toImage(_width, _height);
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      return Uint8List.fromList(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
      picture.dispose();
    }
  });
  return result!;
}

int _pixel(Uint8List bytes, double x, double y) =>
    ByteData.sublistView(bytes)
        .getUint32(4 * ((y * _height).floor() * _width + (x * _width).floor()));

void main() {
  test('diagonal geometry and non-linear progress', () {
    const size = Size(350, 200);
    final half = const PrismSweepClipper(.5).getClip(size);
    expect(half.contains(const Offset(30, 30)), isTrue);
    expect(half.contains(const Offset(320, 170)), isFalse);
    expect(
      const PrismSweepClipper(1).getClip(size).contains(const Offset(349, 199)),
      isTrue,
    );
    expect(prismSweepCurve.transform(.1), lessThan(.1));
    expect(prismSweepCurve.transform(.9), greaterThan(.9));
    expect(prismSweepDuration, const Duration(milliseconds: 650));
  });

  testWidgets(
    'raster frame changes diagonal regions, not black background; interruption preserves frame',
    (tester) async {
      await tester.pumpWidget(_preview(0));
      final old = await _raster(tester);
      await tester.pumpWidget(_preview(3, reduced: true));
      final target = await _raster(tester);
      await tester.pumpWidget(_preview(0, reduced: true));
      await tester.pumpWidget(_preview(3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final mid = await _raster(tester);
      expect(_pixel(old, .2, .4), isNot(_pixel(target, .2, .4)));
      expect(_pixel(old, .7, .4), isNot(_pixel(target, .7, .4)));
      expect(_pixel(mid, .2, .4), _pixel(target, .2, .4));
      expect(_pixel(mid, .7, .4), _pixel(old, .7, .4));
      for (final sample in [old, target, mid]) {
        expect(_pixel(sample, .5, .1), 0x000000ff);
        expect(_pixel(sample, .01, .5), 0x000000ff);
      }
      await tester.pumpWidget(_preview(16));
      final restarted = await _raster(tester);
      expect(restarted, orderedEquals(mid));
      await tester.pumpAndSettle();
      final finished = await _raster(tester);
      await tester.pumpWidget(_preview(16, reduced: true));
      expect(await _raster(tester), orderedEquals(finished));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reduced motion resolves target instantly even during a sweep', (
    tester,
  ) async {
    await tester.pumpWidget(_preview(0));
    await tester.pumpWidget(_preview(4));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(_preview(16, reduced: true));
    final immediate = await _raster(tester);
    await tester.pumpAndSettle();
    expect(await _raster(tester), orderedEquals(immediate));
    expect(tester.takeException(), isNull);
  });
}
