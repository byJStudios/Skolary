import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../../domain/calendar_models.dart';
import '../../domain/timetable_source.dart';

/// Separate cache identity includes the local account, Untis tenant, student,
/// and explicit mapping generation. A different mapping never reads old slots.
class UntisCacheScope {
  UntisCacheScope({
    required String account,
    required String school,
    required String student,
    required String mappingVersion,
  }) : digest = sha256
           .convert(
             utf8.encode(
               jsonEncode([account, school, student, mappingVersion]),
             ),
           )
           .toString() {
    if ([
      account,
      school,
      student,
      mappingVersion,
    ].any((s) => s.trim().isEmpty || s.length > 512)) {
      throw ArgumentError('Incomplete timetable cache scope.');
    }
  }
  final String digest;
  String get filename => 'skolary_untis_cache_v1_$digest.sqlite';
}

class SqliteUntisDayCache implements TimetableDayCache {
  SqliteUntisDayCache._(
    this._db,
    this.scope,
    this.clock,
    this.maxAge,
    this.maxDays,
    this._key,
  );
  final sqlite.Database _db;
  final UntisCacheScope scope;
  final DateTime Function() clock;
  final Duration maxAge;
  final int maxDays;
  final (sqlite.DatabaseFactory, String) _key;
  bool _closed = false;
  static final _opened = <(sqlite.DatabaseFactory, String)>{};

  /// Explicit factory and separate filename, never the main school DB.
  static Future<SqliteUntisDayCache> open({
    required sqlite.DatabaseFactory factory,
    required String databasePath,
    required UntisCacheScope scope,
    required DateTime Function() clock,
    Duration maxAge = const Duration(days: 7),
    int maxDays = 42,
  }) async {
    if (path.basename(databasePath) != scope.filename ||
        maxDays < 1 ||
        maxDays > 90 ||
        maxAge <= Duration.zero ||
        maxAge > const Duration(days: 30)) {
      throw ArgumentError('Invalid cache configuration.');
    }
    final key = (factory, databasePath);
    if (!_opened.add(key)) throw StateError('Cache already open.');
    try {
      final db = await factory.openDatabase(
        databasePath,
        options: sqlite.OpenDatabaseOptions(
          version: 1,
          singleInstance: true,
          onCreate: (db, version) async {
            await db.execute(
              'CREATE TABLE untis_day (day TEXT PRIMARY KEY NOT NULL, scope TEXT NOT NULL, fetched TEXT NOT NULL, payload TEXT NOT NULL, digest TEXT NOT NULL)',
            );
          },
        ),
      );
      return SqliteUntisDayCache._(db, scope, clock, maxAge, maxDays, key);
    } catch (_) {
      _opened.remove(key);
      rethrow;
    }
  }

  static String _day(DateTime date) {
    if (date.isUtc) throw ArgumentError('School-local date required.');
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  String _digest(String key, String stamp, String payload) => sha256
      .convert(utf8.encode(jsonEncode([scope.digest, key, stamp, payload])))
      .toString();
  void _requireOpen() {
    if (_closed) throw StateError('Cache closed.');
  }

  static void _validate(List<JStudiosV070Slot> slots) {
    if (slots.length > 128) throw const FormatException('Too many slots.');
    final ids = <String>{};
    int end = 0;
    for (final s in slots) {
      if (!RegExp(r'^untis:[1-9][0-9]*$').hasMatch(s.id) ||
          !ids.add(s.id) ||
          s.subjectId == null ||
          s.subjectId! <= 0 ||
          s.startMinute < end ||
          s.endMinute <= s.startMinute ||
          s.endMinute > 1440 ||
          [s.room, s.teacher, s.note].any((v) => v.length > 2048)) {
        throw const FormatException('Invalid cached slot.');
      }
      end = s.endMinute;
    }
  }

  @override
  Future<void> write(TimetableDay day) async {
    _requireOpen();
    final key = _day(day.day);
    final fetched = day.fetchedAt;
    if (day.origin != TimetableOrigin.remote ||
        fetched == null ||
        !fetched.isUtc ||
        fetched.isAfter(clock().toUtc())) {
      throw ArgumentError('Only verified remote days can be cached.');
    }
    _validate(day.slots);
    final stamp = fetched.toIso8601String();
    final payload = jsonEncode(day.slots.map((s) => s.toJson()).toList());
    if (utf8.encode(payload).length > 1024 * 1024) {
      throw const FormatException('Cache day too large.');
    }
    await _db.transaction((txn) async {
      final previous = await txn.query(
        'untis_day',
        where: 'day=?',
        whereArgs: [key],
      );
      if (previous.isNotEmpty) {
        final old = _decode(previous.single, key, day.day);
        if (old.fetchedAt!.isAfter(fetched)) return;
        if (old.fetchedAt == fetched && previous.single['payload'] != payload) {
          throw StateError('Conflicting timetable timestamp.');
        }
      }
      await txn.insert('untis_day', {
        'day': key,
        'scope': scope.digest,
        'fetched': stamp,
        'payload': payload,
        'digest': _digest(key, stamp, payload),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      final rows = await txn.query(
        'untis_day',
        columns: ['day', 'fetched'],
        orderBy: 'fetched DESC, day DESC',
      );
      for (final row in rows.skip(maxDays)) {
        await txn.delete('untis_day', where: 'day=?', whereArgs: [row['day']]);
      }
    });
  }

  TimetableDay _decode(Map<String, Object?> row, String key, DateTime day) {
    if (row['scope'] != scope.digest ||
        row['day'] != key ||
        row['fetched'] is! String ||
        row['payload'] is! String) {
      throw const FormatException('Foreign cache row.');
    }
    final stamp = row['fetched'] as String, payload = row['payload'] as String;
    if (utf8.encode(payload).length > 1024 * 1024 ||
        row['digest'] != _digest(key, stamp, payload)) {
      throw const FormatException('Invalid cache digest.');
    }
    final fetched = DateTime.parse(stamp);
    if (!fetched.isUtc || fetched.toIso8601String() != stamp) {
      throw const FormatException('Invalid cache timestamp.');
    }
    final raw = jsonDecode(payload);
    if (raw is! List) throw const FormatException('Invalid slots.');
    final slots = raw
        .map((r) => JStudiosV070Slot.fromJson(r as Map<String, dynamic>))
        .toList();
    _validate(slots);
    if (jsonEncode(slots.map((s) => s.toJson()).toList()) != payload) {
      throw const FormatException('Noncanonical cache.');
    }
    return TimetableDay(
      day: day,
      origin: TimetableOrigin.remote,
      slots: slots,
      fetchedAt: fetched,
    );
  }

  @override
  Future<TimetableDay?> read(DateTime day) async {
    _requireOpen();
    final key = _day(day);
    final rows = await _db.query('untis_day', where: 'day=?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    final value = _decode(rows.single, key, day);
    final now = clock().toUtc();
    if (value.fetchedAt!.isAfter(now) ||
        now.difference(value.fetchedAt!) > maxAge) {
      return null;
    }
    return value;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _db.close();
    } finally {
      _opened.remove(_key);
    }
  }
}
