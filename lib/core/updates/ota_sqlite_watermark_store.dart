// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import 'ota_gate.dart';
import 'ota_manifest.dart';

/// Separate database: no school, identity, signature or legal data. The
/// platform must explicitly supply the app-private database location/factory.
class OtaSqliteWatermarkStore
    implements OtaWatermarkStore, OtaDailyCatalogStore {
  OtaSqliteWatermarkStore._(this._db);
  final sqlite.Database _db;
  static const filename = 'skolary_ota_watermark_v1.sqlite';
  static const _table = 'ota_watermarks';
  static const _dailyTable = 'ota_daily_catalogs';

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
        onOpen: (db) async {
          // Additive and backward-compatible with b64/b65's version 1 database.
          await db.execute(
            'CREATE TABLE IF NOT EXISTS $_dailyTable (channel TEXT PRIMARY KEY NOT NULL, day TEXT NOT NULL, envelope TEXT NOT NULL)',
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

  @override
  Future<String?> readDailyCatalog(OtaChannel channel, String day) async {
    final rows = await _db.query(
      _dailyTable,
      columns: ['envelope'],
      where: 'channel = ? AND day = ?',
      whereArgs: [channel.name, day],
    );
    return rows.isEmpty ? null : rows.single['envelope'] as String;
  }

  @override
  Future<void> rememberDailyCatalog(
    OtaWatermark mark,
    String day,
    String envelope,
  ) async {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
        envelope.isEmpty ||
        envelope.length > 128 * 1024) {
      throw const FormatException('Invalid daily update cache');
    }
    await _db.transaction((txn) async {
      if (await _read(txn, mark.channel) != encodeOtaWatermark(mark)) return;
      await txn.insert(_dailyTable, {
        'channel': mark.channel.name,
        'day': day,
        'envelope': envelope,
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
    });
  }

  Future<void> close() => _db.close();
}
