import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schul_manager_2/features/profile/photo_crop.dart';

void main() {
  test('crop exports a 256 px square and stays inside original image', () {
    final original = img.Image(width: 400, height: 300);
    for (final pixel in original) {
      pixel.r = pixel.x % 255;
      pixel.g = pixel.y % 255;
    }
    final bytes = Uint8List.fromList(img.encodePng(original));
    final output = JStudiosV075PhotoCrop.crop(
      bytes,
      zoom: 1,
      translation: Offset.zero,
      viewportSize: 244,
    );
    final decoded = img.decodeImage(output);
    expect(decoded, isNotNull);
    expect(decoded!.width, 256);
    expect(decoded.height, 256);
    final moved = JStudiosV075PhotoCrop.crop(
      bytes,
      zoom: 2,
      translation: const Offset(24, -19),
      viewportSize: 244,
    );
    expect(img.decodeImage(moved)?.width, 256);
    expect(moved, isNot(equals(output)));
  });
}
