// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import 'ota_gate.dart';
import 'ota_manifest.dart';

/// Separate database: no school, identity, signature or legal data. The
/// platform must explicitly supply the app-private database location/factory.
class OtaSqliteWatermarkStore implements OtaWatermarkStore {
  OtaSqliteWatermarkStore._(this._db);
  final sqlite.Database _db;
  static const filename = 'skolary_ota_watermark_v1.sqlite';
  static const _table = 'ota_watermarks';

  static Future<OtaSqliteWatermarkStore> open({
    required sqlite.DatabaseFactory factory,
    required String databasePath,
  }) async {
    if (path.basename(databasePath) != filename) {
      throw ArgumentError('Invalid update database path');
    }
    final db = await factory.openDatabase(
      databasePath,
      options: sqlite.OpenDatabaseOptions(
        version: 1,
        singleInstance: false,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE $_table (channel TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
          );
        },
      ),
    );
    return OtaSqliteWatermarkStore._(db);
  }

  static Future<String?> _read(
    sqlite.DatabaseExecutor db,
    OtaChannel channel,
  ) async {
    final rows = await db.query(
      _table,
      columns: ['value'],
      where: 'channel = ?',
      whereArgs: [channel.name],
    );
    if (rows.isEmpty) return null;
    return rows.single['value'] as String;
  }

  @override
  Future<String?> read(OtaChannel channel) => _read(_db, channel);

  @override
  Future<bool> compareAndSet(
    OtaChannel channel,
    String? expected,
    String next,
  ) async {
    final mark = decodeOtaWatermark(next, channel);
    return _db.transaction((txn) async {
      final current = await _read(txn, channel);
      if (current != expected) return false;
      if (current != null) {
        final previous = decodeOtaWatermark(current, channel);
        if (mark.sequence < previous.sequence ||
            mark.build < previous.build ||
            ((mark.sequence == previous.sequence ||
                    mark.build == previous.build) &&
                (mark.build != previous.build ||
                    mark.fingerprint != previous.fingerprint))) {
          throw StateError('Nonmonotonic update watermark write');
        }
        final changed = await txn.update(
          _table,
          {'value': next},
          where: 'channel = ? AND value = ?',
          whereArgs: [channel.name, current],
        );
        return changed == 1;
      }
      await txn.insert(_table, {'channel': channel.name, 'value': next});
      return true;
    });
  }

  Future<void> close() => _db.close();
}
