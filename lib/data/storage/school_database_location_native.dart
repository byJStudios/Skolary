import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

Future<(sqlite.DatabaseFactory, String, bool)> resolveSchoolDatabaseLocation({
  required String fileName,
  String? rootDirectory,
  sqlite.DatabaseFactory? factory,
}) async {
  final root = rootDirectory ?? (await getApplicationSupportDirectory()).path;
  final folder = Directory(path.join(root, 'jstudios_school_records'));
  await folder.create(recursive: true);

  final sqlite.DatabaseFactory resolvedFactory;
  if (factory != null) {
    resolvedFactory = factory;
  } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    ffi.sqfliteFfiInit();
    resolvedFactory = ffi.databaseFactoryFfi;
  } else {
    resolvedFactory = sqlite.databaseFactory;
  }

  final databasePath = path.normalize(
    path.absolute(path.join(folder.path, fileName)),
  );
  return (resolvedFactory, databasePath, false);
}

void configureSyntheticBrowserDatabase({
  required sqlite.DatabaseFactory factory,
  required String allowedFileName,
}) => throw UnsupportedError('Synthetic browser storage is web-only.');

void configurePrivateBrowserDatabase({
  required sqlite.DatabaseFactory factory,
  required String allowedFileName,
}) => throw UnsupportedError('Private browser storage is web-only.');
