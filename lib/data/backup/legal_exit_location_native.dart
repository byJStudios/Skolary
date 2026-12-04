import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

Future<sqlite.Database?> openExistingLegalExitDatabase(String scope) async {
  if (!RegExp(r'^school_[a-f0-9]{64}\.sqlite$').hasMatch(scope)) {
    throw ArgumentError('Invalid export scope.');
  }
  final root = await getApplicationSupportDirectory();
  final folder = path.join(root.path, 'jstudios_school_records');
  final folderType = await FileSystemEntity.type(folder, followLinks: false);
  if (folderType == FileSystemEntityType.notFound) return null;
  if (folderType != FileSystemEntityType.directory) {
    throw StateError('Unexpected school database location.');
  }
  final file = path.join(folder, scope);
  final type = await FileSystemEntity.type(file, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file) {
    throw StateError('Unexpected school database.');
  }
  final sqlite.DatabaseFactory factory;
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    ffi.sqfliteFfiInit();
    factory = ffi.databaseFactoryFfi;
  } else {
    factory = sqlite.databaseFactory;
  }
  return factory.openDatabase(
    file,
    options: sqlite.OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
}
