import 'package:sqflite/sqflite.dart' as sqlite;

Future<(sqlite.DatabaseFactory, String)> resolveLegalDatabaseLocation(
  String scope,
) async {
  throw UnsupportedError(
    'Legal receipt storage is not verified on this platform.',
  );
}
