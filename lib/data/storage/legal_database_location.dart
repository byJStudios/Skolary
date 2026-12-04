import 'package:sqflite/sqflite.dart' as sqlite;

import 'legal_database_location_unsupported.dart'
    if (dart.library.io) 'legal_database_location_native.dart'
    as platform;

Future<(sqlite.DatabaseFactory, String)> resolveLegalDatabaseLocation(
  String scope,
) => platform.resolveLegalDatabaseLocation(scope);
