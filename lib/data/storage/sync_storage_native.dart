import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'sync_storage.dart';

SyncStorage createSyncStorage() => NativeSyncStorage();

class NativeSyncStorage implements SyncStorage {
  NativeSyncStorage({this.rootDirectory});
  final String? rootDirectory;

  Future<Directory> _directory(String directory, String scope) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope)) {
      throw ArgumentError('Invalid sync scope');
    }
    final root = rootDirectory ?? (await getApplicationSupportDirectory()).path;
    final folder = Directory(path.join(root, directory, scope));
    await folder.create(recursive: true);
    return folder;
  }

  Future<File> _baseFile(String scope) async {
    final folder = await _directory('jstudios_sync_bases', scope);
    return File(path.join(folder.path, 'last_good_base_v080.json'));
  }

  @override
  Future<String?> readBase(String scope) async {
    final file = await _baseFile(scope);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> writeBase(String scope, List<int> bytes) async {
    final target = await _baseFile(scope);
    final temporary = File('${target.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    if (sha256.convert(await temporary.readAsBytes()).toString() !=
        sha256.convert(bytes).toString()) {
      throw StateError('Sync-Basis konnte nicht verifiziert werden.');
    }
    if (await target.exists()) {
      await target.delete();
    }
    await temporary.rename(target.path);
  }

  @override
  Future<String> writeBackup(
    String scope,
    String prefix,
    List<int> bytes,
  ) async {
    if (!RegExp(r'^[a-z_]+$').hasMatch(prefix)) {
      throw ArgumentError('Invalid sync backup prefix');
    }
    final folder = await _directory('jstudios_sync_backups', scope);
    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final destination = File(path.join(folder.path, '${prefix}_$stamp.json'));
    await destination.writeAsBytes(bytes, flush: true);
    final stored = await destination.readAsBytes();
    if (sha256.convert(stored).toString() != sha256.convert(bytes).toString()) {
      throw const FileSystemException(
        'Sync-Backup konnte nicht verifiziert werden.',
      );
    }
    return destination.path;
  }
}
