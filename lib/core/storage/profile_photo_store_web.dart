// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'profile_photo_store.dart';

ProfilePhotoStore createProfilePhotoStore() => WebProfilePhotoStore();

/// Durable, origin-local storage using the existing preferences adapter.
/// A single value is replaced atomically by the browser's storage backend.
/// No original image or unscoped account identifier is stored.
class WebProfilePhotoStore implements ProfilePhotoStore {
  WebProfilePhotoStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;
  static const _maxBytes = 1024 * 1024;

  String _key(String key) {
    if (!RegExp(r'^[a-f0-9]{64}\.jpg$').hasMatch(key)) {
      throw ArgumentError('Invalid profile photo key');
    }
    return 'jstudios.profile.photo.v1.$key';
  }

  @override
  Future<Uint8List?> read(String key) async {
    final encoded = await _preferences.getString(_key(key));
    if (encoded == null ||
        encoded.isEmpty ||
        encoded.length > ((_maxBytes + 2) ~/ 3) * 4) {
      return null;
    }
    try {
      final bytes = base64Decode(encoded);
      return bytes.isEmpty || bytes.length > _maxBytes ? null : bytes;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    final storageKey = _key(key);
    if (bytes.isEmpty || bytes.length > _maxBytes) {
      throw const FormatException('Invalid profile photo size');
    }
    // Storage/quota exceptions must reach the editor. Do not report success.
    await _preferences.setString(storageKey, base64Encode(bytes));
  }

  @override
  Future<void> remove(String key) => _preferences.remove(_key(key));
}
