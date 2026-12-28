import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../domain/school_share.dart';
import '../core/updates/update_activity_gate.dart';
import '../core/updates/update_pause_lease.dart';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart' as sqlite;

import '../domain/calendar_models.dart';
import '../domain/grade_calculator.dart';
import '../domain/school_models.dart';
import '../domain/sync/snapshot_protocol.dart';

import '../domain/timetable_core.dart';
import '../domain/timetable_provider.dart';
import 'storage/school_database_location.dart';

export '../domain/calendar_models.dart';
export '../domain/school_models.dart';
export '../domain/school_share.dart';

part 'school_calendar_store.dart';
part 'school_sharing_store.dart';

/// v0.5.1: local, per-identity school records.
/// Existing v0.5.0 records remain intact during the v1 -> v2 migration.
class JStudiosSchoolRepository {
  JStudiosSchoolRepository._(this._connection);

  final _JStudiosSchoolConnection _connection;
  sqlite.Database get _database => _connection.database;
  String get accountScope => _connection.accountScope;
  Stream<void> get changes => _connection.changes.stream;
  static final _connections =
      <(sqlite.DatabaseFactory, String), _JStudiosSchoolConnection>{};
  static final _poolTails = <(sqlite.DatabaseFactory, String), Future<void>>{};
  static final _updateActivity = ScopedUpdateActivity();

  /// Acquire only after sync owners have drained and the UI has stopped new
  /// edits. Applies to every repository lease and open for this account.
  static UpdatePauseLease? pauseForUpdate(String tenantId, String userId) =>
      _updateActivity.tryPause(scopedFileName(tenantId, userId));

  // Serialize lifecycle changes, not SQL queries. Each repository retains
  // its own close semantics, while SQLite serializes the shared connection.
  static Future<T> _withPool<T>(
    (sqlite.DatabaseFactory, String) key,
    Future<T> Function() action,
  ) async {
    final predecessor = _poolTails[key];
    final gate = Completer<void>();
    _poolTails[key] = gate.future;
    if (predecessor != null) await predecessor;
    try {
      return await action();
    } finally {
      if (identical(_poolTails[key], gate.future)) _poolTails.remove(key);
      gate.complete();
    }
  }

  Future<JStudiosSchoolRepository> share() => _updateActivity.run(
    accountScope,
    () => _withPool(_connection.key, () async {
      if (_closing || !identical(_connections[_connection.key], _connection)) {
        throw StateError('SQLite-Verbindung wird geschlossen.');
      }
      _connection.leases++;
      return JStudiosSchoolRepository._(_connection);
    }),
  );

  void _signalChange() => _connection.changes.add(null);
  Future<T> _write<T>(Future<T> Function() action) => _run(() async {
    final result = await action();
    _signalChange();
    return result;
  });
  final Set<Future<dynamic>> _pending = <Future<dynamic>>{};
  bool _closing = false;
  Future<void>? _closeFuture;

  /// Only these v0.7.5 school tables are part of v0.8.0 RC1 sync.
  /// Device-specific preferences, licenses, signatures and tokens are excluded.
  static const syncTables = <String>[
    'subjects',
    'grades',
    'report_grades',
    'attendance',
    'school_schedule_templates',
    'school_schedule_days',
    'school_schedule_overrides',
    'school_schedule_week_versions',
    'school_schedule_history',
    'school_subject_defaults',
    'school_subject_labels',
    'school_subject_colors',
    'school_absence_intervals',
    'school_assessments',
  ];

  /// Consistent read transaction: no mixture of before/after edits.
  Future<Map<String, List<Map<String, Object?>>>> exportSyncTables() => _run(
    () => _database.transaction((txn) async {
      final result = <String, List<Map<String, Object?>>>{};
      for (final table in syncTables) {
        result[table] = await _syncRows(txn, table);
      }
      return result;
    }),
  );

  // Keep the original fingerprint for unrestricted subjects.
  static Future<List<Map<String, Object?>>> _syncRows(
    sqlite.DatabaseExecutor db,
    String table,
  ) async {
    final rows = await db.query(table);
    if (table != 'subjects') return rows;
    return [
      for (final row in rows)
        if (row['semesters'] == null)
          (Map<String, Object?>.of(row)..remove('semesters'))
        else
          row,
    ];
  }

  /// Transactional replacement only after higher-level conflict checks,
  /// encrypted-account validation and local backup. No user_version changes.
  Future<void> importSyncTables(
    Map<String, List<Map<String, Object?>>> tables, {
    required String expectedLocalFingerprint,
    bool notifyChanges = true,
    bool Function()? mayImport,
  }) => _run(() async {
    if (tables.keys.toSet().length != syncTables.length ||
        !tables.keys.toSet().containsAll(syncTables)) {
      throw const FormatException(
        'Cloud-Tabellen stimmen nicht mit der App überein.',
      );
    }
    await _database.transaction((txn) async {
      // Prevent data loss even if another open editor writes after the
      // network comparison. This check and replacement share one SQL lock.
      final current = <String, List<Map<String, Object?>>>{};
      for (final table in syncTables) {
        current[table] = await _syncRows(txn, table);
      }
      if (JStudiosV080Snapshot(tables: current).fingerprint !=
          expectedLocalFingerprint) {
        throw StateError(
          'Schuldaten wurden während der Synchronisation geändert.',
        );
      }
      if (mayImport?.call() == false) {
        throw StateError('Local import paused.');
      }
      for (final table in syncTables.reversed) {
        await txn.delete(table);
      }
      for (final table in syncTables) {
        for (final row in tables[table]!) {
          if (table == 'subjects') {
            JStudiosSubject.decodeTerms(row['semesters']);
          }
          await txn.insert(
            table,
            row,
            conflictAlgorithm: sqlite.ConflictAlgorithm.abort,
          );
        }
      }
      final violations = await txn.rawQuery('PRAGMA foreign_key_check');
      if (violations.isNotEmpty) {
        throw const FormatException('Ungültige Beziehungen in Cloud-Daten.');
      }
      if (mayImport?.call() == false) {
        throw StateError('Local import paused.');
      }
    });
    if (notifyChanges) _signalChange();
  });

  /// Dry-run a candidate inside a transaction that ALWAYS rolls back.
  /// This prevents an invalid automatic merge from reaching OneDrive.
  Future<void> validateSyncTables(
    Map<String, List<Map<String, Object?>>> tables, {
    required String expectedLocalFingerprint,
  }) => _run(() async {
    if (tables.keys.toSet().length != syncTables.length ||
        !tables.keys.toSet().containsAll(syncTables)) {
      throw const FormatException('Unvollständige Merge-Tabellen.');
    }
    try {
      await _database.transaction((txn) async {
        final current = <String, List<Map<String, Object?>>>{};
        for (final table in syncTables) {
          current[table] = await _syncRows(txn, table);
        }
        if (JStudiosV080Snapshot(tables: current).fingerprint !=
            expectedLocalFingerprint) {
          throw StateError(
            'Lokaler Stand wurde vor Merge-Validierung geändert.',
          );
        }
        for (final table in syncTables.reversed) {
          await txn.delete(table);
        }
        for (final table in syncTables) {
          for (final row in tables[table]!) {
            if (table == 'subjects') {
              JStudiosSubject.decodeTerms(row['semesters']);
            }
            await txn.insert(
              table,
              row,
              conflictAlgorithm: sqlite.ConflictAlgorithm.abort,
            );
          }
        }
        final bad = await txn.rawQuery('PRAGMA foreign_key_check');
        if (bad.isNotEmpty) {
          throw const FormatException('Merge verletzt Fremdschlüssel.');
        }
        // An intentional exception forces sqflite to roll the transaction
        // back, even when all validation checks passed.
        throw const _JStudiosMergeValidationRollback();
      });
    } on _JStudiosMergeValidationRollback {
      return;
    }
  });

  /// Strict local-backup validation in addition to the rollback-only SQL
  /// dry run. Imported column names are never accepted as arbitrary SQL.
  Future<void> validateBackupTables(
    Map<String, List<Map<String, Object?>>> tables, {
    required String expectedLocalFingerprint,
  }) async {
    if (tables.length != syncTables.length ||
        !tables.keys.toSet().containsAll(syncTables)) {
      throw const FormatException('Invalid backup table set.');
    }
    await _run(() async {
      for (final table in syncTables) {
        final columns = await _database.rawQuery('PRAGMA table_info($table)');
        final types = {
          for (final col in columns)
            col['name'] as String: col['type'] as String,
        };
        for (final row in tables[table]!) {
          if (table == 'subjects') {
            JStudiosSubject.decodeTerms(row['semesters']);
          }
          final keys = row.keys.toSet();
          if (table == 'subjects') keys.add('semesters');
          if (keys.length != types.length || !keys.containsAll(types.keys)) {
            throw const FormatException('Invalid backup column set.');
          }
          for (final entry in row.entries) {
            final value = entry.value;
            if ((types[entry.key] == 'INTEGER' && value is! int) ||
                (types[entry.key] == 'TEXT' && value is! String)) {
              throw const FormatException('Invalid backup column type.');
            }
            if (entry.key == 'entries_json' ||
                entry.key == 'before_json' ||
                entry.key == 'after_json') {
              JStudiosV070Store.validateSlots(
                JStudiosV070Store._decodeSlots(value),
              );
            }
          }
          if (table == 'school_absence_intervals') {
            final ranges = JStudiosV070Store._decodeCovered(
              row['covered_json'] as String,
            );
            var end = row['from_minute'] as int;
            for (final range in ranges) {
              if (range.startMinute < end ||
                  range.endMinute <= range.startMinute ||
                  range.endMinute > (row['to_minute'] as int)) {
                throw const FormatException('Invalid absence coverage.');
              }
              end = range.endMinute;
            }
          }
        }
      }
    });
    await validateSyncTables(
      tables,
      expectedLocalFingerprint: expectedLocalFingerprint,
    );
  }

  static String scopedFileName(String tenantId, String userId) {
    if (tenantId.trim().isEmpty || userId.trim().isEmpty) {
      throw ArgumentError('A Microsoft tenant ID and user ID are required.');
    }
    final digest = sha256.convert(
      utf8.encode('${tenantId.trim()}|${userId.trim()}'),
    );
    return 'school_$digest.sqlite';
  }

  static Future<JStudiosSchoolRepository> open({
    required String tenantId,
    required String userId,
    String? rootDirectory,
    sqlite.DatabaseFactory? factory,
    void Function(String)? onPhase,
  }) async {
    final fileName = scopedFileName(tenantId, userId);
    return _updateActivity.run(fileName, () async {
      onPhase?.call('Lokalen Speicherpfad ermitteln …');
      final (
        resolvedFactory,
        databasePath,
        singleInstance,
      ) = await resolveSchoolDatabaseLocation(
        fileName: fileName,
        rootDirectory: rootDirectory,
        factory: factory,
      );
      final key = (resolvedFactory, databasePath);
      onPhase?.call('SQLite-Verbindung anfordern …');
      return _withPool(key, () async {
        final existing = _connections[key];
        if (existing != null) {
          existing.leases++;
          return JStudiosSchoolRepository._(existing);
        }
        onPhase?.call('SQLite-Datei öffnen und Schema prüfen …');
        final database = await resolvedFactory.openDatabase(
          databasePath,
          options: sqlite.OpenDatabaseOptions(
            version: 3,
            // The pool owns the only closable handle; individual tabs own leases.
            singleInstance: singleInstance,
            onConfigure: (db) async {
              onPhase?.call('SQLite-Verbindung konfigurieren …');
              await db.execute('PRAGMA foreign_keys = ON');
            },
            // Additive schema changes only; user_version stays at 3 so the previous
            // application still reads existing school data after a rollback.
            onOpen: (db) async {
              final columns = await db.rawQuery('PRAGMA table_info(subjects)');
              if (!columns.any((c) => c['name'] == 'semesters')) {
                await db.execute(
                  'ALTER TABLE subjects ADD COLUMN semesters TEXT',
                );
              }
              onPhase?.call('Vorhandene SQLite-Tabellen prüfen …');
              final objects = await db.rawQuery(
                "SELECT name FROM sqlite_master WHERE type IN ('table','index')",
              );
              final names = objects.map((row) => row['name']).toSet();
              if (!names.containsAll(syncTables) ||
                  !names.containsAll(const [
                    'school_absence_semester_idx',
                    'school_assessments_day_idx',
                  ])) {
                onPhase?.call('Fehlende SQLite-Tabellen initialisieren …');
                await JStudiosV070Store.ensureSchema(db);
              }
            },
            onCreate: (db, version) async {
              await db.execute('''
            CREATE TABLE subjects (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL COLLATE NOCASE UNIQUE,
              created_at TEXT NOT NULL,
              category TEXT NOT NULL DEFAULT 'regular'
            )
          ''');
              await db.execute('''
            CREATE TABLE grades (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              subject_id INTEGER NOT NULL,
              grade_tenths INTEGER NOT NULL CHECK(grade_tenths BETWEEN 10 AND 60),
              weight INTEGER NOT NULL CHECK(weight BETWEEN 1 AND 5),
              kind TEXT NOT NULL CHECK(kind IN ('written', 'oral', 'other')),
              created_at TEXT NOT NULL,
              semester TEXT NOT NULL DEFAULT 'unassigned',
              performed_on TEXT NOT NULL DEFAULT '',
              note TEXT NOT NULL DEFAULT '',
              FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE
            )
          ''');
              await db.execute(
                'CREATE INDEX grades_subject_idx ON grades(subject_id)',
              );
              await _createReportTable(db);
              await _createAttendanceTable(db);
            },
            onUpgrade: (db, oldVersion, newVersion) async {
              if (oldVersion < 2) {
                // Legacy grades have an unknown semester: never silently reassign.
                await db.execute(
                  "ALTER TABLE subjects ADD COLUMN category TEXT NOT NULL DEFAULT 'regular'",
                );
                await db.execute(
                  "ALTER TABLE grades ADD COLUMN semester TEXT NOT NULL DEFAULT 'unassigned'",
                );
                await _createReportTable(db);
              }
              if (oldVersion < 3) {
                await db.execute(
                  "ALTER TABLE grades ADD COLUMN performed_on TEXT NOT NULL DEFAULT ''",
                );
                await db.execute(
                  "ALTER TABLE grades ADD COLUMN note TEXT NOT NULL DEFAULT ''",
                );
                await _createAttendanceTable(db);
              }
            },
          ),
        );
        final connection = _JStudiosSchoolConnection(key, database, fileName);
        _connections[key] = connection;
        return JStudiosSchoolRepository._(connection);
      });
    });
  }

  static Future<void> _createReportTable(sqlite.DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE report_grades (
        subject_id INTEGER NOT NULL,
        semester TEXT NOT NULL,
        grade INTEGER NOT NULL CHECK(grade BETWEEN 1 AND 6),
        entered_at TEXT NOT NULL,
        PRIMARY KEY(subject_id, semester),
        FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE
      )
    ''');
  }

  static Future<void> _createAttendanceTable(sqlite.DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE attendance (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        day TEXT NOT NULL,
        lessons INTEGER NOT NULL CHECK(lessons BETWEEN 1 AND 16),
        status TEXT NOT NULL CHECK(status IN ('pending','excused','unexcused')),
        kind TEXT NOT NULL CHECK(kind IN ('absence','late')),
        semester TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX attendance_semester_day_idx ON attendance(semester, day)',
    );
  }

  // Compatibility entry points for historical callers. The domain layer
  // owns all calculations; the repository does not define grading policy.
  static double? weightedAverage(Iterable<JStudiosGrade> grades) =>
      GradeCalculator.weightedAverage(grades);

  static double? provisionalAverage(Iterable<JStudiosGrade> grades) =>
      GradeCalculator.provisionalAverage(grades);

  static int fromPercent(int percent) => GradeCalculator.fromPercent(percent);

  static double? officialAverage(
    Iterable<JStudiosSubject> subjects,
    Iterable<JStudiosReportGrade> reportGrades,
  ) => GradeCalculator.officialAverage(subjects, reportGrades);

  Future<T> _run<T>(Future<T> Function() callback) {
    if (_closing) {
      throw StateError('Diese Datenbankverbindung wird geschlossen.');
    }
    final operation = _updateActivity.run(accountScope, callback);
    _pending.add(operation);
    operation.then<void>(
      (_) => _pending.remove(operation),
      onError: (Object _, StackTrace _) => _pending.remove(operation),
    );
    return operation;
  }

  Future<List<JStudiosSubject>> subjects() => _run(() async {
    final rows = await _database.query(
      'subjects',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(JStudiosSubject.fromRow).toList(growable: false);
  });

  Future<List<JStudiosGrade>> grades({int? subjectId}) => _run(() async {
    final rows = await _database.query(
      'grades',
      where: subjectId == null ? null : 'subject_id = ?',
      whereArgs: subjectId == null ? null : <Object>[subjectId],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(JStudiosGrade.fromRow).toList(growable: false);
  });

  Future<List<JStudiosReportGrade>> reportGrades({String? semester}) =>
      _run(() async {
        final rows = await _database.query(
          'report_grades',
          where: semester == null ? null : 'semester = ?',
          whereArgs: semester == null ? null : <Object>[semester],
          orderBy: 'subject_id ASC',
        );
        return rows.map(JStudiosReportGrade.fromRow).toList(growable: false);
      });

  static String _checkSubjectName(String name) {
    final normalized = name.trim();
    if (normalized.isEmpty || normalized.length > 80) {
      throw ArgumentError('Fachname muss 1 bis 80 Zeichen enthalten.');
    }
    return normalized;
  }

  static String _checkCategory(String category) {
    if (!const <String>{
      'regular',
      'sport',
      'religion',
      'differentiation',
    }.contains(category)) {
      throw ArgumentError('Unbekannter Fachbereich.');
    }
    return category;
  }

  Future<int> addSubject(
    String name, {
    String category = 'regular',
    Set<String> semesters = const {},
  }) => _write(
    () => _database.insert('subjects', {
      'semesters': JStudiosSubject.encodeTerms(semesters),
      'name': _checkSubjectName(name),
      'category': _checkCategory(category),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }),
  );

  /// Atomically create subjects and optional initial grades. One committed
  /// change notification, never one notification per row. No partial batch.
  Future<List<int>> addSubjectsWithInitialGrades(
    List<({String name, int? gradeTenths})> items, {
    required String semester,
  }) async {
    if (items.isEmpty) return <int>[];
    if (items.length > 100 || semester.trim().isEmpty || semester.length > 32) {
      throw ArgumentError('Invalid subject batch');
    }
    final validated = [
      for (final item in items)
        (name: _checkSubjectName(item.name), gradeTenths: item.gradeTenths),
    ];
    for (final item in validated) {
      final grade = item.gradeTenths;
      if (grade != null && (grade < 10 || grade > 60)) {
        throw ArgumentError('Invalid initial grade');
      }
    }
    return _write(
      () => _database.transaction((txn) async {
        final ids = <int>[];
        final now = DateTime.now().toUtc().toIso8601String();
        for (final item in validated) {
          final id = await txn.insert('subjects', {
            'name': item.name,
            'category': 'regular',
            'created_at': now,
          });
          ids.add(id);
          final grade = item.gradeTenths;
          if (grade != null) {
            await txn.insert('grades', {
              'subject_id': id,
              'grade_tenths': grade,
              'weight': 1,
              'kind': 'other',
              'semester': semester,
              'performed_on': '',
              'note': '',
              'created_at': now,
            });
          }
        }
        return ids;
      }),
    );
  }

  Future<void> updateSubject(
    int id, {
    required String name,
    required String category,
    Set<String>? semesters,
  }) => _write(() async {
    await _database.update(
      'subjects',
      {
        if (semesters != null)
          'semesters': JStudiosSubject.encodeTerms(semesters),
        'name': _checkSubjectName(name),
        'category': _checkCategory(category),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  });

  Future<void> deleteSubject(int id) => _write(() async {
    await _database.delete('subjects', where: 'id = ?', whereArgs: [id]);
  });

  /// Existing method signature remains valid; new school-grade entries use
  /// weight=1. Old weights are retained for historical compatibility only.
  Future<int> addGrade({
    required int subjectId,
    required int gradeTenths,
    required int weight,
    required String kind,
    String semester = 'unassigned',
    DateTime? performedOn,
    String note = '',
  }) => _write(() {
    if (gradeTenths < 10 || gradeTenths > 60) {
      throw ArgumentError('Noten liegen zwischen 1,0 und 6,0.');
    }
    if (weight < 1 || weight > 5) {
      throw ArgumentError('Gewichtung muss 1 bis 5 sein.');
    }
    if (!const <String>{'written', 'oral', 'other'}.contains(kind)) {
      throw ArgumentError('Unbekannte Leistungsart.');
    }
    if (semester.trim().isEmpty || semester.length > 32) {
      throw ArgumentError('Ungültiges Schulhalbjahr.');
    }
    if (note.length > 500) throw ArgumentError('Notiz ist zu lang.');
    return _database.insert('grades', {
      'performed_on': performedOn == null ? '' : _dateOnly(performedOn),
      'note': note.trim(),
      'subject_id': subjectId,
      'grade_tenths': gradeTenths,
      'weight': weight,
      'kind': kind,
      'semester': semester,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  });

  Future<void> updateGrade({
    required int id,
    required int subjectId,
    required int gradeTenths,
    required String kind,
    required String semester,
    DateTime? performedOn,
    String note = '',
  }) => _write(() async {
    if (note.length > 500) throw ArgumentError('Notiz ist zu lang.');
    if (gradeTenths < 10 || gradeTenths > 60) {
      throw ArgumentError('Noten liegen zwischen 1,0 und 6,0.');
    }
    if (!const <String>{'written', 'oral', 'other'}.contains(kind)) {
      throw ArgumentError('Unbekannte Leistungsart.');
    }
    if (semester.trim().isEmpty || semester.length > 32) {
      throw ArgumentError('Ungültiges Schulhalbjahr.');
    }
    await _database.update(
      'grades',
      {
        'performed_on': performedOn == null ? '' : _dateOnly(performedOn),
        'note': note.trim(),
        'subject_id': subjectId,
        'grade_tenths': gradeTenths,
        'kind': kind,
        'semester': semester,
        'weight': 1,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  });

  Future<void> deleteGrade(int id) => _write(() async {
    await _database.delete('grades', where: 'id = ?', whereArgs: [id]);
  });

  Future<void> setReportGrade({
    required int subjectId,
    required String semester,
    required int grade,
  }) => _write(() async {
    if (grade < 1 || grade > 6) {
      throw ArgumentError('Zeugnisnoten liegen zwischen 1 und 6.');
    }
    if (semester.trim().isEmpty || semester.length > 32) {
      throw ArgumentError('Ungültiges Schulhalbjahr.');
    }
    await _database.insert('report_grades', {
      'subject_id': subjectId,
      'semester': semester,
      'grade': grade,
      'entered_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
  });

  Future<void> deleteReportGrade({
    required int subjectId,
    required String semester,
  }) => _write(() async {
    await _database.delete(
      'report_grades',
      where: 'subject_id = ? AND semester = ?',
      whereArgs: [subjectId, semester],
    );
  });

  Future<List<JStudiosAttendance>> attendance({String? semester}) =>
      _run(() async {
        final rows = await _database.query(
          'attendance',
          where: semester == null ? null : 'semester = ?',
          whereArgs: semester == null ? null : <Object>[semester],
          orderBy: 'day DESC, id DESC',
        );
        return rows.map(JStudiosAttendance.fromRow).toList(growable: false);
      });

  Future<int> addAttendance({
    required DateTime day,
    required int lessons,
    required String status,
    required String kind,
    required String semester,
    String note = '',
  }) => _write(() async {
    _validateAttendance(lessons, status, kind, semester, note);
    return _database.insert('attendance', {
      'day': _dateOnly(day),
      'lessons': lessons,
      'status': status,
      'kind': kind,
      'semester': semester,
      'note': note.trim(),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  });

  Future<void> updateAttendance({
    required int id,
    required DateTime day,
    required int lessons,
    required String status,
    required String kind,
    required String semester,
    String note = '',
  }) => _write(() async {
    _validateAttendance(lessons, status, kind, semester, note);
    await _database.update(
      'attendance',
      {
        'day': _dateOnly(day),
        'lessons': lessons,
        'status': status,
        'kind': kind,
        'semester': semester,
        'note': note.trim(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  });

  Future<void> deleteAttendance(int id) => _write(() async {
    await _database.delete('attendance', where: 'id = ?', whereArgs: [id]);
  });

  static String _dateOnly(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static void _validateAttendance(
    int lessons,
    String status,
    String kind,
    String semester,
    String note,
  ) {
    if (lessons < 1 || lessons > 16) {
      throw ArgumentError('Stundenzahl muss zwischen 1 und 16 liegen.');
    }
    if (!const {'pending', 'excused', 'unexcused'}.contains(status)) {
      throw ArgumentError('Unbekannter Entschuldigungsstatus.');
    }
    if (!const {'absence', 'late'}.contains(kind)) {
      throw ArgumentError('Unbekannte Fehlzeitenart.');
    }
    if (semester.trim().isEmpty || semester.length > 32) {
      throw ArgumentError('Ungültiges Halbjahr.');
    }
    if (note.length > 500) {
      throw ArgumentError('Notiz darf höchstens 500 Zeichen enthalten.');
    }
  }

  Future<void> close() => _closeFuture ??= _closeSafely();

  Future<void> _closeSafely() async {
    _closing = true;
    while (_pending.isNotEmpty) {
      await Future.wait<dynamic>(
        _pending.toList(),
        eagerError: false,
      ).catchError((Object _) => <dynamic>[]);
    }
    await _withPool(_connection.key, () async {
      _connection.leases--;
      if (_connection.leases == 0) {
        _connections.remove(_connection.key);
        unawaited(_connection.changes.close());
        if (_database.isOpen) await _database.close();
      }
    });
  }
}

class _JStudiosSchoolConnection {
  _JStudiosSchoolConnection(this.key, this.database, this.accountScope);
  final String accountScope;
  final (sqlite.DatabaseFactory, String) key;
  final sqlite.Database database;
  final changes = StreamController<void>.broadcast();
  int leases = 1;
}

class _JStudiosMergeValidationRollback implements Exception {
  const _JStudiosMergeValidationRollback();
}
