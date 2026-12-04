import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'profile_photo_store.dart';

ProfilePhotoStore createProfilePhotoStore() => NativeProfilePhotoStore();

class NativeProfilePhotoStore implements ProfilePhotoStore {
  NativeProfilePhotoStore({this.rootDirectory});
  final String? rootDirectory;

  Future<File> _fileFor(String key) async {
    if (!RegExp(r'^[a-f0-9]{64}\.jpg$').hasMatch(key)) {
      throw ArgumentError('Invalid profile photo key');
    }
    final root = rootDirectory ?? (await getApplicationSupportDirectory()).path;
    final directory = Directory(
      '$root${Platform.pathSeparator}'
      'JStudios${Platform.pathSeparator}ProfilePhotos',
    );
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return File('${directory.path}${Platform.pathSeparator}$key');
  }

  @override
  Future<Uint8List?> read(String key) async {
    final file = await _fileFor(key);
    if (!await file.exists()) {
      return null;
    }
    try {
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    final file = await _fileFor(key);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    try {
      if (await file.exists()) {
        await file.delete();
      }
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  @override
  Future<void> remove(String key) async {
    final file = await _fileFor(key);
    if (await file.exists()) {
      await file.delete();
    }
  }
}
