import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schul_manager_2/features/excuses/signature_drawing.dart';
import 'package:schul_manager_2/features/excuses/signature_raster.dart';

void main() {
  test('neutral screen fragments are flagged but sparse legacy ink is not', () {
    final bitmap = img.Image(width: 680, height: 200, numChannels: 3);
    img.fill(bitmap, color: img.ColorRgb8(255, 255, 255));
    for (var x = 20; x < 640; x++) {
      bitmap.setPixelRgb(x, 100, 0, 0, 0);
    }
    final clean = Uint8List.fromList(img.encodePng(bitmap));
    expect(SignatureRaster.isSuspicious(clean), isFalse);
    for (var y = 0; y < 200; y++) {
      for (var x = 0; x < 230; x++) {
        bitmap.setPixelRgb(x, y, 0, 0, 0);
      }
    }
    final damaged = Uint8List.fromList(img.encodePng(bitmap));
    expect(SignatureRaster.isSuspicious(damaged), isTrue);
    expect(SignatureRaster.preview(damaged).suspicious, isTrue);
  });
  test(
    'stored preview is independent, opaque and does not change originals',
    () {
      final drawing = SignatureDrawing()..startStroke(const Offset(100, 100));
      final original = SignatureRaster.encode(drawing)!;
      final before = List<int>.of(original);
      final preview = SignatureRaster.preview(original);
      expect(preview.suspicious, isFalse);
      final bitmap = img.decodePng(preview.png)!;
      expect(bitmap.getPixel(0, 0).r, 255);
      expect(bitmap.getPixel(0, 0).a, 255);
      expect(bitmap.getPixel(100, 100).b, 0xa8);
      expect(original, before);
      final noise = img.Image(width: 680, height: 200, numChannels: 3);
      img.fill(noise, color: img.ColorRgb8(240, 40, 100));
      final noisy = Uint8List.fromList(img.encodePng(noise));
      expect(SignatureRaster.preview(noisy).suspicious, isTrue);
    },
  );
  test('CPU PNG export is deterministic with transparent background and only blue ink', () {
    final drawing = SignatureDrawing()
      ..startStroke(const Offset(20, 20))
      ..extendStroke(const Offset(660, 180))
      ..startStroke(const Offset(100, 100));
    for (final scale in [1, 3]) {
      final bytes = SignatureRaster.encode(drawing, scale: scale)!;
      expect(SignatureRaster.encode(drawing, scale: scale), bytes);
      final bitmap = img.decodePng(bytes)!;
      expect(bitmap.width, 680 * scale);
      expect(bitmap.height, 200 * scale);
      expect(bitmap.getPixel(0, 0).a, 0);
      expect(bitmap.getPixel(300 * scale, 10 * scale).a, 0);
      expect(bitmap.getPixel(100 * scale, 100 * scale).a, 255);
      var ink = 0;
      for (final pixel in bitmap) {
        if (pixel.a == 0) continue;
        ink++;
        if (pixel.r != 0x24 || pixel.g != 0x5f || pixel.b != 0xa8) {
          fail('Unexpected pixel in signature raster');
        }
      }
      expect(ink, greaterThan(1000 * scale));
      expect(ink, lessThan(bitmap.width * bitmap.height ~/ 8));
    }
  });
  test('blank and invalid scale remain distinct', () {
    final drawing = SignatureDrawing();
    expect(SignatureRaster.encode(drawing), isNull);
    expect(
      () => SignatureRaster.encode(drawing, scale: 2),
      throwsArgumentError,
    );
  });
}
