import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schul_manager_2/core/profile_photo.dart';
import 'package:schul_manager_2/features/profile/photo_crop.dart';

void main() {
  test(
    'source preparation keeps non-square composition for interactive crop',
    () {
      final image = img.Image(width: 800, height: 400);
      for (final pixel in image) {
        pixel.r = pixel.x < 400 ? 235 : 25;
        pixel.g = pixel.y < 200 ? 235 : 25;
        pixel.b = 50;
      }
      final jpeg = Uint8List.fromList(img.encodeJpg(image, quality: 95));
      final prepared = ProfilePhotoRepository.prepareForInteractiveCrop(jpeg);
      final decoded = img.decodeImage(prepared)!;
      expect(decoded.width, 800);
      expect(decoded.height, 400);
      expect(decoded.getPixel(10, 10).r, greaterThan(150));
      expect(decoded.getPixel(790, 10).r, lessThan(100));
    },
  );

  test('cropping happens only after choosing zoom and position', () {
    final original = img.Image(width: 1000, height: 500);
    for (final pixel in original) {
      pixel.r = pixel.x < 500 ? 240 : 20;
      pixel.g = 65;
    }
    final source = Uint8List.fromList(img.encodePng(original));
    final prepared = ProfilePhotoRepository.prepareForInteractiveCrop(source);
    final centered = JStudiosV075PhotoCrop.crop(
      prepared,
      zoom: 1,
      translation: Offset.zero,
      viewportSize: 244,
    );
    final moved = JStudiosV075PhotoCrop.crop(
      prepared,
      zoom: 2,
      translation: const Offset(122, 0),
      viewportSize: 244,
    );
    final centerImage = img.decodeImage(centered)!;
    final shiftedImage = img.decodeImage(moved)!;
    expect(centerImage.width, 256);
    expect(centerImage.height, 256);
    expect(shiftedImage.width, 256);
    // Images should remain different: drag and zoom affect stored pixels.
    expect(moved, isNot(equals(centered)));
    expect(
      shiftedImage.getPixel(128, 128).r,
      greaterThan(centerImage.getPixel(128, 128).r),
    );
  });
}
