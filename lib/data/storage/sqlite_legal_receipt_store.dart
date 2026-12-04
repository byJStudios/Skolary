import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../../core/legal_acceptance.dart';
import '../../core/legal_release_bundle.dart';
import 'legal_database_location.dart';

/// Separate SQLite legal receipt database with immutable account binding.
/// No school data access, migration or network. Native account opening
/// requires the explicit legal release build gate; fixtures stay separate.
final class SqliteLegalReceiptStore implements LegalReceiptStore {
  SqliteLegalReceiptStore._(this._db, this.scope);

  final sqlite.Database _db;
  final String scope;
  bool _closed = false;
  static final _hash = RegExp(r'^[a-f0-9]{64}$');

  static Future<SqliteLegalReceiptStore> openFixture({
    required sqlite.DatabaseFactory factory,
    required String scope,
    required String databasePath,
  }) async {
    if (!_hash.hasMatch(scope) ||
        path.basename(databasePath) !=
            'skolary_legal_fixture_v1_$scope.sqlite') {
      throw ArgumentError('Invalid fixture legal receipt location.');
    }
    return _open(factory: factory, scope: scope, databasePath: databasePath);
  }

  static Future<SqliteLegalReceiptStore> openAccount(String scope) async {
    if (!LegalReleaseBundle.enabled || !_hash.hasMatch(scope)) {
      throw StateError('Legal account store is not enabled.');
    }
    final (factory, databasePath) = await resolveLegalDatabaseLocation(scope);
    if (path.basename(databasePath) != 'skolary_legal_v1_$scope.sqlite') {
      throw StateError('Invalid account receipt location.');
    }
    return _open(factory: factory, scope: scope, databasePath: databasePath);
  }

  static Future<SqliteLegalReceiptStore> _open({
    required sqlite.DatabaseFactory factory,
    required String scope,
    required String databasePath,
  }) async {
    final db = await factory.openDatabase(
      databasePath,
      options: sqlite.OpenDatabaseOptions(
        version: 1,
        singleInstance: false,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE account_binding (singleton INTEGER PRIMARY KEY CHECK(singleton = 1), scope TEXT NOT NULL)',
          );
          await db.insert('account_binding', {'singleton': 1, 'scope': scope});
          await db.execute(
            'CREATE TABLE legal_receipts (fingerprint TEXT PRIMARY KEY NOT NULL, raw TEXT NOT NULL CHECK(length(raw) BETWEEN 1 AND 4096))',
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          throw StateError('Unknown legal receipt schema.');
        },
        onDowngrade: (db, oldVersion, newVersion) async {
          throw StateError('Unknown legal receipt schema.');
        },
      ),
    );
    try {
      final rows = await db.query('account_binding');
      if (rows.length != 1 ||
          rows.single['singleton'] != 1 ||
          rows.single['scope'] != scope) {
        throw StateError('Legal receipt account mismatch.');
      }
      // A broken or missing receipt table is unavailable, not a vacant store.
      await db.query(
        'legal_receipts',
        columns: ['fingerprint', 'raw'],
        limit: 1,
      );
      return SqliteLegalReceiptStore._(db, scope);
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  void _requireScope(String expected, String fingerprint) {
    if (_closed || expected != scope || !_hash.hasMatch(fingerprint)) {
      throw StateError('Legal receipt store unavailable.');
    }
  }

  Future<String?> _read(
    sqlite.DatabaseExecutor executor,
    String fingerprint,
  ) async {
    final rows = await executor.query(
      'legal_receipts',
      columns: ['raw'],
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
    );
    if (rows.isEmpty) return null;
    final value = rows.single['raw'];
    if (value is! String || value.isEmpty || value.length > 4096) {
      throw StateError('Invalid receipt storage.');
    }
    return value;
  }

  @override
  Future<String?> read(String scope, String bundleFingerprint) {
    _requireScope(scope, bundleFingerprint);
    return _read(_db, bundleFingerprint);
  }

  @override
  Future<bool> writeIfUnchanged(
    String scope,
    String bundleFingerprint,
    String? expectedRaw,
    String raw,
  ) async {
    _requireScope(scope, bundleFingerprint);
    if (raw.isEmpty || raw.length > 4096) {
      throw ArgumentError('Invalid receipt length.');
    }
    return _db.transaction((txn) async {
      _requireScope(scope, bundleFingerprint);
      final existing = await _read(txn, bundleFingerprint);
      if (existing != expectedRaw) return false;
      if (existing == null) {
        await txn.insert('legal_receipts', {
          'fingerprint': bundleFingerprint,
          'raw': raw,
        });
      } else {
        final count = await txn.update(
          'legal_receipts',
          {'raw': raw},
          where: 'fingerprint = ? AND raw = ?',
          whereArgs: [bundleFingerprint, existing],
        );
        if (count != 1) throw StateError('Legal receipt changed.');
      }
      return true;
    }, exclusive: true);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _db.close();
  }
}
