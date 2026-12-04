import 'package:sqflite/sqflite.dart' as sqlite;

import 'legal_exit_location_unsupported.dart'
    if (dart.library.io) 'legal_exit_location_native.dart'
    as platform;

Future<sqlite.Database?> openExistingLegalExitDatabase(String scope) =>
    platform.openExistingLegalExitDatabase(scope);
