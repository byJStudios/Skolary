import 'dart:typed_data';

import 'profile_photo_store.dart';

ProfilePhotoStore createProfilePhotoStore() => _UnsupportedProfilePhotoStore();

/// Explicit failure for platforms without a durable adapter. Never pretend
/// that an in-memory image was persisted.
class _UnsupportedProfilePhotoStore implements ProfilePhotoStore {
  @override
  Future<Uint8List?> read(String key) async => null;

  @override
  Future<void> write(String key, Uint8List bytes) async =>
      throw UnsupportedError('Profile photo storage is not available');

  @override
  Future<void> remove(String key) async =>
      throw UnsupportedError('Profile photo storage is not available');
}
