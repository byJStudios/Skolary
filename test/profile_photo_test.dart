import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/core/profile_photo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('JStudios Profilbilder v0.3.5', () {
    test('Bild wird quadratisch auf 256 Pixel gebracht', () {
      final original = img.Image(width: 400, height: 200);

      final source = Uint8List.fromList(img.encodePng(original));

      final result = ProfilePhotoRepository.normalizeBytes(source);

      final decoded = img.decodeJpg(result);

      expect(decoded, isNotNull);
      expect(decoded!.width, 256);
      expect(decoded.height, 256);
      expect(result.length, lessThan(1024 * 1024));
    });

    test('Ungueltige Bilddatei wird abgelehnt', () {
      final invalid = Uint8List.fromList([1, 2, 3, 4]);

      expect(
        () => ProfilePhotoRepository.normalizeBytes(invalid),
        throwsA(isA<FormatException>()),
      );
    });

    test('Unterschiedliche Benutzer erhalten eigene Dateien', () {
      const first = MicrosoftUser(
        id: 'user-001',
        tenantId: MicrosoftAuthService.tenantId,
        email: 'one@example.invalid',
        displayName: 'User One',
      );

      const second = MicrosoftUser(
        id: 'user-002',
        tenantId: MicrosoftAuthService.tenantId,
        email: 'two@example.invalid',
        displayName: 'User Two',
      );

      final repository = ProfilePhotoRepository();

      expect(repository.fileName(first), isNot(repository.fileName(second)));

      expect(repository.fileName(first), repository.fileName(first));
    });
  });
}
