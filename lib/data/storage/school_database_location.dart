import 'package:sqflite/sqflite.dart' as sqlite;

import 'school_database_location_unsupported.dart'
    if (dart.library.io) 'school_database_location_native.dart'
    as platform;

typedef SchoolDatabaseLocation = (sqlite.DatabaseFactory, String, bool);

Future<SchoolDatabaseLocation> resolveSchoolDatabaseLocation({
  required String fileName,
  String? rootDirectory,
  sqlite.DatabaseFactory? factory,
}) => platform.resolveSchoolDatabaseLocation(
  fileName: fileName,
  rootDirectory: rootDirectory,
  factory: factory,
);

/// Explicitly register a single synthetic database for the isolated web
/// workspace preview. The normal application never calls this function.
void configureSyntheticBrowserDatabase({
  required sqlite.DatabaseFactory factory,
  required String allowedFileName,
}) => platform.configureSyntheticBrowserDatabase(
  factory: factory,
  allowedFileName: allowedFileName,
);

/// Local-only preview, registered after the existing access gate succeeds.
void configurePrivateBrowserDatabase({
  required sqlite.DatabaseFactory factory,
  required String allowedFileName,
}) => platform.configurePrivateBrowserDatabase(
  factory: factory,
  allowedFileName: allowedFileName,
);
