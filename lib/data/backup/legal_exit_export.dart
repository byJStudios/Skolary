import 'dart:typed_data';

import 'package:sqflite/sqflite.dart' as sqlite;

import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import 'school_portable_export.dart';

/// Deliberately separate from the writable school repository. Only an
/// existing, current-schema database in the authenticated scope is eligible.
/// No migrations, defaults, cloud access or school workspace initialization.
final class LegalExitExport {
  LegalExitExport({
    required this.scope,
    required this.openExistingReadOnly,
    required this.sessionActive,
    required this.now,
  });
  final String scope;
  final Future<sqlite.Database?> Function(String scope) openExistingReadOnly;
  final bool Function() sessionActive;
  final DateTime Function() now;
  bool _busy = false;
  bool _revoked = false;
  void _requireActive() {
    if (_revoked) throw StateError('Export session closed.');
    try {
      if (!sessionActive()) throw StateError('Export session closed.');
    } catch (_) {
      _revoked = true;
      rethrow;
    }
  }

  /// null means no existing local database, never an empty replacement.
  Future<Uint8List?> export() async {
    if (_busy || !RegExp(r'^school_[a-f0-9]{64}\.sqlite$').hasMatch(scope)) {
      throw StateError('Export unavailable.');
    }
    _busy = true;
    sqlite.Database? db;
    try {
      _requireActive();
      db = await openExistingReadOnly(scope);
      _requireActive();
      if (db == null) return null;
      await db.execute('PRAGMA query_only = ON');
      final rows = await db.transaction((txn) async {
        _requireActive();
        final version = await txn.rawQuery('PRAGMA user_version');
        if (version.single.values.single != 3) {
          throw StateError('Unsupported local schema.');
        }
        final tables = <String, List<Map<String, Object?>>>{};
        for (final table in JStudiosSchoolRepository.syncTables) {
          _requireActive();
          final schema = await txn.rawQuery('PRAGMA table_info($table)');
          final names = schema.map((row) => row['name']).toSet();
          final columns = [...SchoolPortableExport.columns[table]!];
          if (table == 'subjects' && !names.contains('semesters')) {
            columns.remove('semesters');
          }
          if (names.length != columns.length || !names.containsAll(columns)) {
            throw StateError('Unsupported export table schema.');
          }
          final objects = await txn.rawQuery(
            "SELECT type FROM sqlite_master WHERE name = ?",
            [table],
          );
          if (objects.length != 1 || objects.single['type'] != 'table') {
            throw StateError('Invalid export table.');
          }
          final records = await txn.query(table, columns: columns);
          tables[table] = table != 'subjects'
              ? records
              : [
                  for (final row in records)
                    if (row['semesters'] == null)
                      (Map<String, Object?>.of(row)..remove('semesters'))
                    else
                      row,
                ];
        }
        _requireActive();
        return tables;
      }, exclusive: false);
      _requireActive();
      final bytes = SchoolPortableExport.encode(
        JStudiosV080Snapshot(tables: rows),
        now(),
      );
      await db.close();
      db = null;
      _requireActive();
      return bytes;
    } finally {
      try {
        await db?.close();
      } finally {
        _busy = false;
      }
    }
  }
}
