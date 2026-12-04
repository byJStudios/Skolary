import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schul_manager_2/features/profile/photo_crop.dart';

void main() {
  Uint8List sample() {
    final image = img.Image(width: 320, height: 180);
    for (final pixel in image) {
      pixel.r = pixel.x < 160 ? 220 : 70;
      pixel.g = 160;
      pixel.b = 90;
    }
    return Uint8List.fromList(img.encodePng(image));
  }

  test('free translation exports background outside source bounds', () {
    final original = sample();
    const background = Color(0xFF91B3D5);
    final jpeg = JStudiosV075PhotoCrop.crop(
      original,
      zoom: 0.25,
      translation: const Offset(1000, 1000),
      viewportSize: 244,
      backgroundColor: background,
    );
    final output = img.decodeImage(jpeg)!;
    expect(output.width, 256);
    expect(output.height, 256);
    final center = output.getPixel(128, 128);
    expect((center.r - 145).abs(), lessThan(12));
    expect((center.g - 179).abs(), lessThan(12));
    expect((center.b - 213).abs(), lessThan(12));
  });

  test('unrestricted zoom below 1 keeps image and background visible', () {
    final original = sample();
    final jpeg = JStudiosV075PhotoCrop.crop(
      original,
      zoom: 0.35,
      translation: Offset.zero,
      viewportSize: 244,
      backgroundColor: Colors.white,
    );
    final output = img.decodeImage(jpeg)!;
    expect(output.getPixel(128, 128).r, lessThan(245));
    expect(output.getPixel(0, 0).r, greaterThan(242));
  });

  test('automatic background reflects the source image border', () {
    final auto = JStudiosV075PhotoCrop.suggestedBackground(sample());
    expect(auto.r, greaterThan(0.2));
    expect(auto.g, greaterThan(0.4));
    expect(auto.b, lessThan(0.5));
  });
}
