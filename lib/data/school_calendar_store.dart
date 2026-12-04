part of 'school_repository.dart';

/// Calendar data is held in additive tables in the same per-account SQLite DB.
/// Version 3 remains readable by the v0.6.5 application after source rollback.
/// Existing attendance entries are neither converted nor overwritten.
class JStudiosV070Store implements TimetableProvider {
  JStudiosV070Store(this.parent);
  final JStudiosSchoolRepository parent;

  static Future<void> ensureSchema(sqlite.Database db) async {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_schedule_templates (
          id TEXT PRIMARY KEY, name TEXT NOT NULL,
          is_active INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_schedule_days (
          template_id TEXT NOT NULL, weekday INTEGER NOT NULL,
          entries_json TEXT NOT NULL,
          PRIMARY KEY(template_id, weekday),
          FOREIGN KEY(template_id) REFERENCES school_schedule_templates(id)
          ON DELETE CASCADE)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_schedule_overrides (
          day TEXT PRIMARY KEY, entries_json TEXT NOT NULL,
          changed_at TEXT NOT NULL)
      ''');
      // v0.7.3: additive, effective-dated recurring changes. The legacy
      // template remains the historical baseline. Existing exceptions survive.
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_schedule_week_versions (
          template_id TEXT NOT NULL,
          weekday INTEGER NOT NULL,
          effective_from TEXT NOT NULL,
          entries_json TEXT NOT NULL,
          changed_at TEXT NOT NULL,
          PRIMARY KEY(template_id, weekday, effective_from),
          FOREIGN KEY(template_id) REFERENCES school_schedule_templates(id)
          ON DELETE CASCADE)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_schedule_history (
          id TEXT PRIMARY KEY, day TEXT NOT NULL, scope TEXT NOT NULL,
          template_id TEXT NOT NULL, before_json TEXT NOT NULL,
          after_json TEXT NOT NULL, changed_at TEXT NOT NULL)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_subject_defaults (
          subject_id INTEGER PRIMARY KEY,
          teacher TEXT NOT NULL DEFAULT '',
          room TEXT NOT NULL DEFAULT '',
          FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE)
      ''');
      // RC2: optional labels. Separate table: old slots/subjects remain intact.
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_subject_labels (
          subject_id INTEGER PRIMARY KEY,
          subject_short TEXT NOT NULL DEFAULT '',
          teacher_short TEXT NOT NULL DEFAULT '',
          FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_subject_colors (
          subject_id INTEGER PRIMARY KEY, argb INTEGER NOT NULL,
          FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_absence_intervals (
          id TEXT PRIMARY KEY, day TEXT NOT NULL,
          from_minute INTEGER NOT NULL CHECK(from_minute >= 0 AND from_minute < 1440),
          to_minute INTEGER NOT NULL CHECK(to_minute > from_minute AND to_minute <= 1440),
          covered_json TEXT NOT NULL,
          kind TEXT NOT NULL CHECK(kind IN ('absence','late')),
          status TEXT NOT NULL CHECK(status IN ('pending','excused','unexcused')),
          semester TEXT NOT NULL, note TEXT NOT NULL,
          created_at TEXT NOT NULL)
      ''');
      await txn.execute('''
        CREATE INDEX IF NOT EXISTS school_absence_semester_idx
        ON school_absence_intervals(semester, day)
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS school_assessments (
          id TEXT PRIMARY KEY,
          day TEXT NOT NULL,
          from_minute INTEGER NOT NULL,
          to_minute INTEGER NOT NULL,
          subject_id INTEGER NOT NULL,
          kind TEXT NOT NULL CHECK(kind IN ('exam','test')),
          title TEXT NOT NULL,
          notes TEXT NOT NULL DEFAULT '',
          semester TEXT NOT NULL,
          created_at TEXT NOT NULL,
          FOREIGN KEY(subject_id) REFERENCES subjects(id) ON DELETE CASCADE
        )
      ''');
      await txn.execute('''
        CREATE INDEX IF NOT EXISTS school_assessments_day_idx
        ON school_assessments(semester, day)
      ''');
    });
  }

  static String newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static DateTime _monday(DateTime d) => DateTime(
    d.year,
    d.month,
    d.day,
  ).subtract(Duration(days: d.weekday - DateTime.monday));

  static String _effectiveWeek(DateTime d) => _day(_monday(d));

  /// Resolve the effective recurring version, excluding one-off overrides.
  /// A version applies on its Monday and later, never to earlier weeks.
  static Future<List<JStudiosV070Slot>> _templateForDate(
    sqlite.DatabaseExecutor executor,
    DateTime date,
  ) async {
    final versions = await executor.rawQuery(
      '''
      SELECT v.entries_json FROM school_schedule_week_versions v
      JOIN school_schedule_templates t ON t.id = v.template_id
      WHERE t.is_active = 1 AND v.weekday = ?
        AND v.effective_from <= ?
      ORDER BY v.effective_from DESC LIMIT 1
    ''',
      [date.weekday, _effectiveWeek(date)],
    );
    if (versions.isNotEmpty) {
      return _decodeSlots(versions.first['entries_json']);
    }
    final legacy = await executor.rawQuery(
      '''
      SELECT d.entries_json FROM school_schedule_days d
      JOIN school_schedule_templates t ON d.template_id = t.id
      WHERE t.is_active = 1 AND d.weekday = ? LIMIT 1
    ''',
      [date.weekday],
    );
    return legacy.isEmpty
        ? <JStudiosV070Slot>[]
        : _decodeSlots(legacy.first['entries_json']);
  }

  static String _encodeSlots(List<JStudiosV070Slot> slots) =>
      jsonEncode(slots.map((e) => e.toJson()).toList());

  static List<JStudiosV070Slot> _decodeSlots(Object? value) {
    if (value == null) {
      return const [];
    }
    return (jsonDecode(value as String) as List<dynamic>)
        .map((e) => JStudiosV070Slot.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static void validateSlots(List<JStudiosV070Slot> slots) {
    final sorted = slots.toList()
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    var end = 0;
    for (final slot in sorted) {
      if (slot.startMinute < 0 ||
          slot.endMinute > 1440 ||
          slot.endMinute <= slot.startMinute) {
        throw ArgumentError('Ungültige Unterrichtszeiten.');
      }
      if (slot.startMinute < end) {
        throw ArgumentError('Unterrichtsstunden überschneiden sich.');
      }
      end = slot.endMinute;
    }
  }

  Future<List<JStudiosV070Template>> templates() => parent._run(() async {
    final rows = await parent._database.query(
      'school_schedule_templates',
      orderBy: 'created_at ASC',
    );
    return rows
        .map(
          (row) => JStudiosV070Template(
            id: row['id'] as String,
            name: row['name'] as String,
            isActive: row['is_active'] == 1,
          ),
        )
        .toList();
  });

  Future<JStudiosV070Template> ensureDefaultTemplate({
    String defaultName = 'Meine Schulwoche',
  }) => parent._run(() async {
    final db = parent._database;
    var created = false;
    final result = await db.transaction((txn) async {
      final rows = await txn.query(
        'school_schedule_templates',
        orderBy: 'is_active DESC, created_at ASC',
      );
      if (rows.isNotEmpty) {
        final row = rows.first;
        return JStudiosV070Template(
          id: row['id'] as String,
          name: row['name'] as String,
          isActive: row['is_active'] == 1,
        );
      }
      final id = newId();
      await txn.insert('school_schedule_templates', {
        'id': id,
        'name': defaultName,
        'is_active': 1,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      // Bell-time placeholders are NOT real scheduled lessons until the user
      // assigns a subject. Unassigned lessons never count as missed minutes.
      for (var weekday = 1; weekday <= 5; weekday++) {
        final slots = [
          for (var i = 0; i < JStudiosV065SchoolBell.lessons.length; i++)
            JStudiosV070Slot(
              id: '${newId()}_$weekday$i',
              startMinute: JStudiosV065SchoolBell.lessons[i].startMinute,
              endMinute: JStudiosV065SchoolBell.lessons[i].endMinute,
            ),
        ];
        await txn.insert('school_schedule_days', {
          'template_id': id,
          'weekday': weekday,
          'entries_json': _encodeSlots(slots),
        });
      }
      created = true;
      return JStudiosV070Template(id: id, name: defaultName, isActive: true);
    });
    if (created) parent._signalChange();
    return result;
  });

  Future<String> createTemplate(String name, {String? copyFrom}) =>
      parent._write(() async {
        if (name.trim().isEmpty || name.trim().length > 70) {
          throw ArgumentError('Name muss zwischen 1 und 70 Zeichen lang sein.');
        }
        final id = newId();
        await parent._database.transaction((txn) async {
          await txn.insert('school_schedule_templates', {
            'id': id,
            'name': name.trim(),
            'is_active': 0,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
          if (copyFrom != null) {
            final rows = await txn.query(
              'school_schedule_days',
              where: 'template_id = ?',
              whereArgs: [copyFrom],
            );
            for (final row in rows) {
              await txn.insert('school_schedule_days', {
                'template_id': id,
                'weekday': row['weekday'],
                'entries_json': row['entries_json'],
              });
            }
          }
        });
        return id;
      });

  Future<void> activateTemplate(String id) => parent._write(() async {
    await parent._database.transaction((txn) async {
      final exists = await txn.query(
        'school_schedule_templates',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (exists.isEmpty) {
        throw StateError('Vorlage existiert nicht.');
      }
      await txn.update('school_schedule_templates', {'is_active': 0});
      await txn.update(
        'school_schedule_templates',
        {'is_active': 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  });

  Future<bool> hasDateOverride(DateTime date) => parent._run(() async {
    final rows = await parent._database.query(
      'school_schedule_overrides',
      columns: ['day'],
      where: 'day = ?',
      whereArgs: [_day(date)],
      limit: 1,
    );
    return rows.isNotEmpty;
  });

  @override
  Future<List<JStudiosV070Slot>> slotsOn(DateTime date) =>
      parent._run(() async {
        final override = await parent._database.query(
          'school_schedule_overrides',
          where: 'day = ?',
          whereArgs: [_day(date)],
          limit: 1,
        );
        if (override.isNotEmpty) {
          return _decodeSlots(override.first['entries_json']);
        }
        return _templateForDate(parent._database, date);
      });

  /// Old API: the template's undated baseline (used by legacy screens).
  Future<List<JStudiosV070Slot>> templateDay(int weekday) =>
      parent._run(() async {
        final rows = await parent._database.rawQuery(
          '''
      SELECT d.entries_json FROM school_schedule_days d
      JOIN school_schedule_templates t ON d.template_id = t.id
      WHERE t.is_active = 1 AND d.weekday = ? LIMIT 1
    ''',
          [weekday],
        );
        return rows.isEmpty
            ? <JStudiosV070Slot>[]
            : _decodeSlots(rows.first['entries_json']);
      });

  /// Edits to a recurring lesson must start with the version valid in the
  /// selected week, not with the undated legacy template.
  Future<List<JStudiosV070Slot>> templateForDate(DateTime date) =>
      parent._run(() => _templateForDate(parent._database, date));

  /// Atomic change: one date, or recurring from the MONDAY of this week.
  /// A recurring change clears only this selected day's stale override so
  /// that this week displays the new schedule immediately. All OTHER dated
  /// exceptions remain explicit, and the historical baseline is unchanged.
  Future<void> saveDay(
    DateTime date,
    List<JStudiosV070Slot> slots, {
    bool onlyThisDate = true,
  }) => parent._write(() async {
    validateSlots(slots);
    await parent._database.transaction((txn) async {
      final now = DateTime.now().toUtc().toIso8601String();
      final templateRows = await txn.query(
        'school_schedule_templates',
        where: 'is_active = 1',
        limit: 1,
      );
      if (templateRows.isEmpty) {
        throw StateError('Keine aktive Wochenvorlage.');
      }
      final templateId = templateRows.first['id'] as String;
      final newJson = _encodeSlots(slots);
      final previous = await txn.query(
        'school_schedule_overrides',
        where: 'day = ?',
        whereArgs: [_day(date)],
        limit: 1,
      );
      final before = previous.isNotEmpty
          ? previous.first['entries_json'] as String
          : _encodeSlots(await _templateForDate(txn, date));
      if (onlyThisDate) {
        await txn.insert('school_schedule_overrides', {
          'day': _day(date),
          'entries_json': newJson,
          'changed_at': now,
        }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      } else {
        await txn.insert('school_schedule_week_versions', {
          'template_id': templateId,
          'weekday': date.weekday,
          'effective_from': _effectiveWeek(date),
          'entries_json': newJson,
          'changed_at': now,
        }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
        // This is the entry being explicitly converted into a recurrence.
        // Never delete unrelated exceptions or previous weeks' records.
        await txn.delete(
          'school_schedule_overrides',
          where: 'day = ?',
          whereArgs: [_day(date)],
        );
      }
      await txn.insert('school_schedule_history', {
        'id': newId(),
        'day': _day(date),
        'scope': onlyThisDate ? 'date' : 'weekly-from-${_effectiveWeek(date)}',
        'template_id': templateId,
        'before_json': before,
        'after_json': newJson,
        'changed_at': now,
      });
    });
  });

  Future<void> resetDayOverride(DateTime date) => parent._write(() async {
    await parent._database.transaction((txn) async {
      final before = await txn.query(
        'school_schedule_overrides',
        where: 'day = ?',
        whereArgs: [_day(date)],
        limit: 1,
      );
      if (before.isEmpty) {
        return;
      }
      await txn.delete(
        'school_schedule_overrides',
        where: 'day = ?',
        whereArgs: [_day(date)],
      );
      await txn.insert('school_schedule_history', {
        'id': newId(),
        'day': _day(date),
        'scope': 'reset',
        'template_id': '',
        'before_json': before.first['entries_json'],
        'after_json': '[]',
        'changed_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  });

  Future<int> historyCount() => parent._run(() async {
    final rows = await parent._database.rawQuery(
      'SELECT COUNT(*) AS count FROM school_schedule_history',
    );
    return rows.first['count'] as int;
  });

  /// Additive per-subject master data; existing timetable slots retain their
  /// individually entered teacher and room when edited or migrated.
  Future<Map<int, ({String teacher, String room})>> subjectDefaults() =>
      parent._run(() async {
        final rows = await parent._database.query('school_subject_defaults');
        return {
          for (final row in rows)
            row['subject_id'] as int: (
              teacher: row['teacher'] as String? ?? '',
              room: row['room'] as String? ?? '',
            ),
        };
      });

  Future<void> saveSubjectDefaults(
    int subjectId, {
    required String teacher,
    required String room,
  }) => parent._write(() async {
    if (teacher.length > 80 || room.length > 60) {
      throw ArgumentError('Lehrkraft oder Raum ist zu lang.');
    }
    await parent._database.insert('school_subject_defaults', {
      'subject_id': subjectId,
      'teacher': teacher.trim(),
      'room': room.trim(),
    }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
  });

  Future<Map<int, ({String subject, String teacher})>> subjectLabels() =>
      parent._run(() async {
        final rows = await parent._database.query('school_subject_labels');
        return {
          for (final row in rows)
            row['subject_id'] as int: (
              subject: row['subject_short'] as String? ?? '',
              teacher: row['teacher_short'] as String? ?? '',
            ),
        };
      });

  Future<void> saveSubjectLabels(
    int subjectId, {
    required String subject,
    required String teacher,
  }) => parent._write(() async {
    final shortSubject = subject.trim();
    final shortTeacher = teacher.trim();
    if (shortSubject.length > 12 || shortTeacher.length > 12) {
      throw ArgumentError('Kürzel darf maximal 12 Zeichen lang sein.');
    }
    await parent._database.insert('school_subject_labels', {
      'subject_id': subjectId,
      'subject_short': shortSubject,
      'teacher_short': shortTeacher,
    }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
  });

  Future<Map<int, int>> subjectColors() => parent._run(() async {
    final rows = await parent._database.query('school_subject_colors');
    return {
      for (final row in rows) row['subject_id'] as int: row['argb'] as int,
    };
  });

  Future<void> setSubjectColor(int subjectId, int argb) =>
      parent._write(() async {
        await parent._database.insert('school_subject_colors', {
          'subject_id': subjectId,
          'argb': argb,
        }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      });

  static List<JStudiosV065TimeRange> _covered(
    JStudiosV065TimeRange selection,
    List<JStudiosV070Slot> slots,
  ) {
    final result = <JStudiosV065TimeRange>[];
    for (final slot in slots.where((s) => s.isAssigned)) {
      final from = selection.startMinute > slot.startMinute
          ? selection.startMinute
          : slot.startMinute;
      final to = selection.endMinute < slot.endMinute
          ? selection.endMinute
          : slot.endMinute;
      if (from < to) {
        result.add(JStudiosV065TimeRange(from, to));
      }
    }
    return _merge(result);
  }

  static List<JStudiosV065TimeRange> _merge(
    List<JStudiosV065TimeRange> ranges,
  ) {
    final sorted = ranges.toList()
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    final output = <JStudiosV065TimeRange>[];
    for (final r in sorted) {
      if (output.isNotEmpty && output.last.endMinute >= r.startMinute) {
        final previous = output.removeLast();
        output.add(
          JStudiosV065TimeRange(
            previous.startMinute,
            previous.endMinute > r.endMinute ? previous.endMinute : r.endMinute,
          ),
        );
      } else {
        output.add(r);
      }
    }
    return output;
  }

  static List<JStudiosV065TimeRange> _decodeCovered(String source) =>
      (jsonDecode(source) as List<dynamic>).map((r) {
        final v = r as List<dynamic>;
        return JStudiosV065TimeRange(v[0] as int, v[1] as int);
      }).toList();

  static String _encodeCovered(List<JStudiosV065TimeRange> ranges) =>
      jsonEncode([
        for (final r in ranges) [r.startMinute, r.endMinute],
      ]);

  static JStudiosV070TimedAbsence _absenceFromRow(Map<String, Object?> row) =>
      JStudiosV070TimedAbsence(
        id: row['id'] as String,
        day: DateTime.parse(row['day'] as String),
        fromMinute: row['from_minute'] as int,
        toMinute: row['to_minute'] as int,
        covered: _decodeCovered(row['covered_json'] as String),
        kind: row['kind'] as String,
        status: row['status'] as String,
        semester: row['semester'] as String,
        note: row['note'] as String,
      );

  Future<List<JStudiosV070TimedAbsence>> timedAbsences({String? semester}) =>
      parent._run(() async {
        final rows = await parent._database.query(
          'school_absence_intervals',
          where: semester == null ? null : 'semester = ?',
          whereArgs: semester == null ? null : [semester],
          orderBy: 'day DESC, created_at DESC',
        );
        return rows.map(_absenceFromRow).toList();
      });

  Future<String> addTimedAbsence({
    required DateTime day,
    required int fromMinute,
    required int toMinute,
    required String kind,
    required String status,
    required String semester,
    String note = '',
  }) => parent._write(() async {
    if (fromMinute < 0 ||
        fromMinute >= 1440 ||
        toMinute > 1440 ||
        toMinute <= fromMinute) {
      throw ArgumentError('Ungültige Von/Bis-Zeit.');
    }
    if (!const {'absence', 'late'}.contains(kind) ||
        !const {'pending', 'excused', 'unexcused'}.contains(status)) {
      throw ArgumentError('Ungültiger Eintragstyp oder Status.');
    }
    if (note.length > 500 || semester.isEmpty) {
      throw ArgumentError('Ungültige Notiz oder Halbjahr.');
    }
    // Resolve the schedule once and preserve a durable minute snapshot.
    final override = await parent._database.query(
      'school_schedule_overrides',
      where: 'day = ?',
      whereArgs: [_day(day)],
      limit: 1,
    );
    final List<JStudiosV070Slot> slots;
    if (override.isNotEmpty) {
      slots = _decodeSlots(override.first['entries_json']);
    } else {
      slots = await _templateForDate(parent._database, day);
    }
    final subjects = await parent._database.query('subjects', columns: ['id']);
    final activeIds = subjects.map((row) => row['id'] as int).toSet();
    final covered = _covered(
      JStudiosV065TimeRange(fromMinute, toMinute),
      slots
          .where((s) => s.subjectId != null && activeIds.contains(s.subjectId))
          .toList(),
    );
    if (covered.isEmpty) {
      throw StateError(
        'Dieser Zeitraum enthält keine geplante Unterrichtszeit.',
      );
    }
    final id = newId();
    await parent._database.transaction((txn) async {
      // Never silently assign conflicting excuse states to identical minutes.
      final rows = await txn.query(
        'school_absence_intervals',
        where: 'day = ? AND semester = ?',
        whereArgs: [_day(day), semester],
      );
      for (final row in rows) {
        if (row['status'] == status) {
          continue;
        }
        final oldRanges = _decodeCovered(row['covered_json'] as String);
        if (covered.any((n) => oldRanges.any((old) => n.overlap(old) > 0))) {
          throw StateError('Überschneidung mit anderem Entschuldigungsstatus.');
        }
      }
      await txn.insert('school_absence_intervals', {
        'id': id,
        'day': _day(day),
        'from_minute': fromMinute,
        'to_minute': toMinute,
        'covered_json': _encodeCovered(covered),
        'kind': kind,
        'status': status,
        'semester': semester,
        'note': note.trim(),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
    return id;
  });

  Future<void> changeTimedAbsenceStatus(String id, String status) =>
      parent._write(() async {
        if (!const {'pending', 'excused', 'unexcused'}.contains(status)) {
          throw ArgumentError('Unbekannter Entschuldigungsstatus.');
        }
        await parent._database.transaction((txn) async {
          final matching = await txn.query(
            'school_absence_intervals',
            where: 'id = ?',
            whereArgs: [id],
            limit: 1,
          );
          if (matching.isEmpty) {
            throw StateError('Fehlzeit existiert nicht mehr.');
          }
          final current = matching.first;
          final ranges = _decodeCovered(current['covered_json'] as String);
          final others = await txn.query(
            'school_absence_intervals',
            where: 'day = ? AND semester = ? AND id <> ?',
            whereArgs: [current['day'], current['semester'], id],
          );
          for (final other in others) {
            if (other['status'] == status) {
              continue;
            }
            final otherRanges = _decodeCovered(other['covered_json'] as String);
            if (ranges.any((a) => otherRanges.any((b) => a.overlap(b) > 0))) {
              throw StateError(
                'Der Status widerspricht einem überlappenden Eintrag.',
              );
            }
          }
          await txn.update(
            'school_absence_intervals',
            {'status': status},
            where: 'id = ?',
            whereArgs: [id],
          );
        });
      });

  Future<void> deleteTimedAbsence(String id) => parent._write(() async {
    await parent._database.delete(
      'school_absence_intervals',
      where: 'id = ?',
      whereArgs: [id],
    );
  });

  static JStudiosV070MinuteTotals summarize(
    List<JStudiosV070TimedAbsence> events,
  ) {
    final byDay = <String, List<JStudiosV065TimeRange>>{};
    final byStatus = <String, List<JStudiosV065TimeRange>>{};
    var pendingCases = 0;
    for (final entry in events) {
      final day = _day(entry.day);
      byDay.putIfAbsent(day, () => []).addAll(entry.covered);
      byStatus
          .putIfAbsent('$day|${entry.status}', () => [])
          .addAll(entry.covered);
      if (entry.status == 'pending') {
        pendingCases++;
      }
    }
    int sum(Iterable<List<JStudiosV065TimeRange>> values) => values.fold<int>(
      0,
      (total, list) =>
          total + _merge(list).fold<int>(0, (a, b) => a + b.duration),
    );
    return JStudiosV070MinuteTotals(
      totalMinutes: sum(byDay.values),
      pendingMinutes: sum(
        byStatus.entries
            .where((e) => e.key.endsWith('|pending'))
            .map((e) => e.value),
      ),
      excusedMinutes: sum(
        byStatus.entries
            .where((e) => e.key.endsWith('|excused'))
            .map((e) => e.value),
      ),
      unexcusedMinutes: sum(
        byStatus.entries
            .where((e) => e.key.endsWith('|unexcused'))
            .map((e) => e.value),
      ),
      pendingCases: pendingCases,
    );
  }

  Future<JStudiosV070MinuteTotals> minuteTotals({String? semester}) async =>
      summarize(await timedAbsences(semester: semester));

  /// A school test/exam is independent of a grade; it never creates a grade.
  Future<List<JStudiosV074Assessment>> assessments({String? semester}) =>
      parent._run(() async {
        final rows = await parent._database.query(
          'school_assessments',
          where: semester == null ? null : 'semester = ?',
          whereArgs: semester == null ? null : [semester],
          orderBy: 'day ASC, from_minute ASC',
        );
        return rows.map(JStudiosV074Assessment.fromRow).toList();
      });

  Future<void> saveAssessment(JStudiosV074Assessment item) =>
      parent._write(() async {
        if (item.title.trim().isEmpty ||
            item.toMinute <= item.fromMinute ||
            item.kind != 'exam' && item.kind != 'test') {
          throw ArgumentError('Arbeit/Test enthält ungültige Angaben.');
        }
        await parent._database.insert(
          'school_assessments',
          item.toRow(),
          conflictAlgorithm: sqlite.ConflictAlgorithm.replace,
        );
      });

  Future<void> deleteAssessment(String id) => parent._write(() async {
    await parent._database.delete(
      'school_assessments',
      where: 'id = ?',
      whereArgs: [id],
    );
  });
}
