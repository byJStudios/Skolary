import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

Future<(sqlite.DatabaseFactory, String)> resolveLegalDatabaseLocation(
  String scope,
) async {
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope)) {
    throw ArgumentError('Invalid account scope.');
  }
  final root = await getApplicationSupportDirectory();
  final folder = Directory(path.join(root.path, 'skolary_legal_receipts_v1'));
  await folder.create(recursive: true);
  final sqlite.DatabaseFactory factory;
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    ffi.sqfliteFfiInit();
    factory = ffi.databaseFactoryFfi;
  } else {
    factory = sqlite.databaseFactory;
  }
  return (factory, path.join(folder.path, 'skolary_legal_v1_$scope.sqlite'));
}
