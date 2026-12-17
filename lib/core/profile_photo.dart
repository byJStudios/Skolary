import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'microsoft_user.dart';
import 'updates/profile_update_activity.dart';
import 'storage/profile_photo_store.dart';
import 'storage/profile_photo_store_unsupported.dart'
    if (dart.library.io) 'storage/profile_photo_store_native.dart'
    if (dart.library.js_interop) 'storage/profile_photo_store_web.dart'
    as platform;

// Skolary by JStudios - v0.3.5
// Lokale, benutzerbezogene Profilbilder.

class ProfilePhotoRepository {
  ProfilePhotoRepository({ProfilePhotoStore? store})
    : _store = store ?? platform.createProfilePhotoStore();

  final ProfilePhotoStore _store;
  static const int maxSourceBytes = 12 * 1024 * 1024;
  static const int photoSize = 256;

  // Niemals E-Mail-Adressen oder Objekt-IDs direkt
  // als Dateinamen verwenden.
  String fileName(MicrosoftUser user) {
    final identity = '${user.tenantId.toLowerCase()}:${user.id.toLowerCase()}';

    return '${sha256.convert(identity.codeUnits)}.jpg';
  }

  Future<Uint8List?> load(MicrosoftUser user) =>
      ProfileUpdateActivity.run(user, () async {
        final bytes = await _store.read(fileName(user));
        if (bytes == null || bytes.isEmpty || bytes.length > 1024 * 1024) {
          return null;
        }
        return bytes;
      });

  Future<void> save(MicrosoftUser user, Uint8List jpegBytes) =>
      ProfileUpdateActivity.run(user, () async {
        if (jpegBytes.isEmpty || jpegBytes.length > 1024 * 1024) {
          throw const FormatException(
            'Das verarbeitete Profilbild ist ungueltig.',
          );
        }
        await _store.write(fileName(user), jpegBytes);
      });

  Future<void> remove(MicrosoftUser user) =>
      ProfileUpdateActivity.run(user, () => _store.remove(fileName(user)));

  // Diese reine Funktion kann ohne Dateisystem
  // automatisiert getestet werden.
  static Uint8List normalizeBytes(Uint8List source) {
    if (source.isEmpty || source.length > maxSourceBytes) {
      throw const FormatException(
        'Die Bilddatei ist leer oder groesser als 12 MB.',
      );
    }

    final decoded = img.decodeImage(source);

    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const FormatException('Die Datei enthaelt kein lesbares Bild.');
    }

    if (decoded.width > 10000 || decoded.height > 10000) {
      throw const FormatException('Die Bildabmessungen sind zu gross.');
    }

    // Beruecksichtigt die Kameraausrichtung.
    final oriented = img.bakeOrientation(decoded);

    // Zentraler quadratischer Zuschnitt.
    final cropped = img.copyResizeCropSquare(
      oriented,
      size: photoSize,
      interpolation: img.Interpolation.linear,
    );

    // Neue JPEG-Datei ohne Original-Metadaten.
    cropped.exif.clear();

    return Uint8List.fromList(img.encodeJpg(cropped, quality: 85));
  }

  // Prepare the complete image for the interactive crop screen.
  // In contrast to normalizeBytes(), this must NEVER crop to a square.
  // Large photos are downscaled without losing the original composition.
  static Uint8List prepareForInteractiveCrop(Uint8List source) {
    if (source.isEmpty || source.length > maxSourceBytes) {
      throw const FormatException(
        'Bilddatei ist leer oder groesser als 12 MB.',
      );
    }
    final decoded = img.decodeImage(source);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const FormatException('Bilddatei konnte nicht gelesen werden.');
    }
    if (decoded.width > 10000 || decoded.height > 10000) {
      throw const FormatException('Bildabmessungen sind zu gross.');
    }
    final oriented = img.bakeOrientation(decoded);
    final longest = oriented.width > oriented.height
        ? oriented.width
        : oriented.height;
    final scaled = longest > 2048
        ? img.copyResize(
            oriented,
            width: oriented.width >= oriented.height ? 2048 : null,
            height: oriented.height > oriented.width ? 2048 : null,
            interpolation: img.Interpolation.linear,
          )
        : oriented;
    scaled.exif.clear();
    return Uint8List.fromList(img.encodeJpg(scaled, quality: 90));
  }

  // Returns an uncropped image; a subsequent confirmation selects its framing.
  // Unlike chooseAndPrepare this does not cut off people's heads or edges.
  static Future<Uint8List?> chooseForInteractiveCrop() async {
    const typeGroup = XTypeGroup(
      label: 'Bilder',
      extensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    final selected = await openFile(acceptedTypeGroups: [typeGroup]);
    if (selected == null) return null;
    final length = await selected.length();
    if (length <= 0 || length > maxSourceBytes) {
      throw const FormatException(
        'Bitte ein Bild mit maximal 12 MB auswaehlen.',
      );
    }
    final bytes = await selected.readAsBytes();
    return compute(prepareForInteractiveCrop, bytes);
  }

  // Gibt null zurueck, wenn der Nutzer
  // die Dateiauswahl abbricht.
  static Future<Uint8List?> chooseAndPrepare() async {
    const typeGroup = XTypeGroup(
      label: 'Bilder',
      extensions: ['jpg', 'jpeg', 'png', 'webp'],
    );

    final selected = await openFile(acceptedTypeGroups: [typeGroup]);

    if (selected == null) return null;

    final length = await selected.length();

    if (length <= 0 || length > maxSourceBytes) {
      throw const FormatException(
        'Bitte ein Bild mit maximal 12 MB auswaehlen.',
      );
    }

    final bytes = await selected.readAsBytes();

    // Bildverarbeitung ausserhalb des UI-Isolates:
    // Das Fenster bleibt bei grossen Fotos fluessig.
    return compute(normalizeBytes, bytes);
  }
}
