import 'package:sqflite/sqflite.dart' as sqlite;

/// Separate read-only PWA recovery entry. The dedicated entrypoint provides
/// verified VFS metadata and the exclusive document lease. No registration
/// with the normal school repository and no schema callbacks.
final class BrowserSchoolRecovery {
  const BrowserSchoolRecovery({
    required this.factory,
    required this.inspect,
    required this.active,
  });
  final sqlite.DatabaseFactory factory;
  final Future<String> Function(String scope) inspect;
  final bool Function() active;
  void _require(String scope) {
    if (!active() ||
        !RegExp(r'^school_[a-f0-9]{64}\.sqlite$').hasMatch(scope)) {
      throw StateError('Browser recovery unavailable.');
    }
  }

  Future<bool> hasNoExistingFiles(String scope) async {
    try {
      _require(scope);
      final result = await inspect(scope);
      _require(scope);
      return result == 'absent';
    } catch (_) {
      return false;
    }
  }

  Future<sqlite.Database?> openExistingReadOnly(String scope) async {
    _require(scope);
    final result = await inspect(scope);
    _require(scope);
    if (result == 'absent') return null;
    if (result != 'present') {
      throw StateError('Browser school storage unknown.');
    }
    final filename = '/private_preview_v1_$scope';
    // databaseExists may suppress VFS errors; false is NOT absence evidence.
    if (!await factory.databaseExists(filename)) {
      throw StateError('Expected browser school database unavailable.');
    }
    _require(scope);
    final db = await factory.openDatabase(
      filename,
      options: sqlite.OpenDatabaseOptions(
        readOnly: true,
        // The web factory rejects false. Its dedicated read-only worker
        // is not shared with ordinary workspace connections.
        singleInstance: true,
      ),
    );
    try {
      _require(scope);
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }
}
