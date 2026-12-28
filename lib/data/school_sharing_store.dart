part of 'school_repository.dart';

extension SchoolSharing on JStudiosSchoolRepository {
  Future<SchoolSharePackage> createSchoolShare({
    required bool subjects,
    required bool timetable,
    required bool assessments,
    required DateTime week,
  }) => _run(
    () => _database.transaction((txn) async {
      if (!subjects && !timetable && !assessments) {
        throw ArgumentError('Empty selection');
      }
      final rows = await txn.query('subjects', orderBy: 'name COLLATE NOCASE');
      final dependencies = <int>{};
      final weekRows = <Map<String, Object?>>[];
      final assessmentRows = <Map<String, Object?>>[];
      if (timetable) {
        final monday = JStudiosV070Store._monday(week);
        for (var i = 0; i < 7; i++) {
          // Local calendar arithmetic, not 24-hour increments across DST.
          final day = DateTime(monday.year, monday.month, monday.day + i);
          final slots = await JStudiosV070Store._templateForDate(txn, day);
          slots.sort((a, b) => a.startMinute.compareTo(b.startMinute));
          weekRows.add({
            'weekday': i + 1,
            'slots': [
              for (final s in slots)
                {
                  'start': s.startMinute,
                  'end': s.endMinute,
                  'subject': s.subjectId,
                  'room': s.room,
                  'teacher': s.teacher,
                },
            ],
          });
          dependencies.addAll(slots.map((s) => s.subjectId).whereType<int>());
        }
      }
      if (assessments) {
        for (final a in await txn.query(
          'school_assessments',
          orderBy: 'day,from_minute',
        )) {
          dependencies.add(a['subject_id'] as int);
          assessmentRows.add({
            'day': a['day'],
            'start': a['from_minute'],
            'end': a['to_minute'],
            'subject': a['subject_id'],
            'kind': a['kind'],
            'title': a['title'],
            'semester': a['semester'],
          });
        }
      }
      final defaults = {
        for (final r in await txn.query('school_subject_defaults'))
          r['subject_id']: r,
      };
      final labels = {
        for (final r in await txn.query('school_subject_labels'))
          r['subject_id']: r,
      };
      final colors = {
        for (final r in await txn.query('school_subject_colors'))
          r['subject_id']: r['argb'],
      };
      final mapping = <int, int>{};
      final subjectRows = <Map<String, Object?>>[];
      for (final row in rows) {
        final id = row['id'] as int;
        if (!subjects && !dependencies.contains(id)) continue;
        final ref = mapping[id] = mapping.length + 1;
        subjectRows.add({
          'id': ref,
          'name': row['name'],
          'category': row['category'],
          if (subjects && row['semesters'] != null)
            'semesters': row['semesters'],
          'teacher': subjects ? (defaults[id]?['teacher'] ?? '') : '',
          'room': subjects ? (defaults[id]?['room'] ?? '') : '',
          'subjectShort': subjects ? (labels[id]?['subject_short'] ?? '') : '',
          'teacherShort': subjects ? (labels[id]?['teacher_short'] ?? '') : '',
          'color': subjects ? colors[id] : null,
        });
      }
      if (!mapping.keys.toSet().containsAll(dependencies)) {
        throw StateError('Missing subject');
      }
      for (final day in weekRows) {
        for (final s in day['slots'] as List<Map<String, Object?>>) {
          s['subject'] = mapping[s['subject']];
        }
      }
      for (final a in assessmentRows) {
        a['subject'] = mapping[a['subject']];
      }
      return SchoolSharePackage.fromData({
        'format': SchoolSharePackage.format,
        'subjects': subjectRows,
        'includeSubjects': subjects,
        'week': timetable ? weekRows : null,
        'assessments': assessments ? assessmentRows : null,
      });
    }),
  );

  Future<SchoolShareReview> reviewSchoolShare(SchoolSharePackage package) =>
      _run(
        () => _database.transaction(
          (txn) => _applyShare(txn, package, write: false),
        ),
      );

  Future<SchoolShareReview> importSchoolShare(
    SchoolShareReview review, {
    bool Function()? mayImport,
  }) => _write(
    () => _database.transaction((txn) async {
      if (review.accountScope != accountScope || mayImport?.call() == false) {
        throw StateError('Wrong or inactive import account');
      }
      final current = await _shareFingerprint(txn);
      if (current != review.fingerprint) {
        throw StateError('School data changed; review again');
      }
      final result = await _applyShare(txn, review.package, write: true);
      if (mayImport?.call() == false) {
        throw StateError('Import cancelled');
      }
      return result;
    }),
  );

  Future<String> _shareFingerprint(sqlite.DatabaseExecutor txn) async =>
      JStudiosV080Snapshot(
        tables: {
          for (final table in JStudiosSchoolRepository.syncTables)
            table: await txn.query(table),
        },
      ).fingerprint;

  Future<SchoolShareReview> _applyShare(
    sqlite.Transaction txn,
    SchoolSharePackage package, {
    required bool write,
  }) async {
    final fingerprint = await _shareFingerprint(txn);
    final data = package.data;
    final now = DateTime.now().toUtc().toIso8601String();
    final local = await txn.query('subjects');
    final byName = <String, Map<String, Object?>>{};
    final ambiguous = <String>{};
    for (final r in local) {
      final key = (r['name'] as String).trim().toLowerCase();
      if (byName.containsKey(key)) ambiguous.add(key);
      byName[key] = r;
    }
    final mapping = <int, int>{};
    final conflicts = <String>[];
    var added = 0, existing = 0, newAssessments = 0, skipped = 0;
    for (final raw in data['subjects'] as List) {
      final s = raw as Map<String, dynamic>;
      final name = (s['name'] as String).trim();
      final key = name.toLowerCase();
      if (ambiguous.contains(key)) {
        throw StateError('Ambiguous existing subject');
      }
      final match = byName[key];
      if (match != null) {
        mapping[s['id'] as int] = match['id'] as int;
        existing++;
        if (match['category'] != s['category']) conflicts.add(name);
        continue;
      }
      added++;
      final id = write
          ? await txn.insert('subjects', {
              'name': name,
              'category': s['category'],
              'semesters': s['semesters'],
              'created_at': now,
            })
          : -added;
      mapping[s['id'] as int] = id;
      if (write && data['includeSubjects'] == true) {
        if (s['teacher'] != '' || s['room'] != '') {
          await txn.insert('school_subject_defaults', {
            'subject_id': id,
            'teacher': s['teacher'],
            'room': s['room'],
          });
        }
        if (s['subjectShort'] != '' || s['teacherShort'] != '') {
          await txn.insert('school_subject_labels', {
            'subject_id': id,
            'subject_short': s['subjectShort'],
            'teacher_short': s['teacherShort'],
          });
        }
        if (s['color'] != null) {
          await txn.insert('school_subject_colors', {
            'subject_id': id,
            'argb': s['color'],
          });
        }
      }
    }

    String scheduleKey(List<List<JStudiosV070Slot>> days) => jsonEncode([
      for (final slots in days)
        [
          for (final s
              in (slots.toList()
                ..sort((a, b) => a.startMinute.compareTo(b.startMinute))))
            [s.startMinute, s.endMinute, s.subjectId, s.room, s.teacher],
        ],
    ]);
    var newTimetable = false;
    if (data['week'] != null) {
      final days = <List<JStudiosV070Slot>>[
        for (final day in data['week'] as List)
          [
            for (final s in day['slots'] as List)
              JStudiosV070Slot(
                id: JStudiosV070Store.newId(),
                startMinute: s['start'] as int,
                endMinute: s['end'] as int,
                subjectId: mapping[s['subject']],
                room: s['room'] as String,
                teacher: s['teacher'] as String,
              ),
          ],
      ];
      for (final slots in days) {
        JStudiosV070Store.validateSlots(slots);
      }
      final key = scheduleKey(days);
      var duplicate = false;
      for (final template in await txn.query('school_schedule_templates')) {
        final records = await txn.query(
          'school_schedule_days',
          where: 'template_id = ?',
          whereArgs: [template['id']],
        );
        final old = {
          for (final r in records)
            r['weekday']: JStudiosV070Store._decodeSlots(r['entries_json']),
        };
        if (scheduleKey([for (var i = 1; i <= 7; i++) old[i] ?? []]) == key) {
          duplicate = true;
          break;
        }
      }
      newTimetable = !duplicate;
      if (write && newTimetable) {
        final id = JStudiosV070Store.newId();
        await txn.insert('school_schedule_templates', {
          'id': id,
          'name': 'Skolary Import',
          'is_active': 0,
          'created_at': now,
        });
        for (var i = 0; i < 7; i++) {
          await txn.insert('school_schedule_days', {
            'template_id': id,
            'weekday': i + 1,
            'entries_json': JStudiosV070Store._encodeSlots(days[i]),
          });
        }
      }
    }
    final localAssessments = (await txn.query('school_assessments'))
        .map((r) => Map<String, Object?>.of(r))
        .toList();
    for (final raw in (data['assessments'] as List?) ?? const []) {
      final a = raw as Map<String, dynamic>;
      final row = <String, Object?>{
        'id': JStudiosV070Store.newId(),
        'day': a['day'],
        'from_minute': a['start'],
        'to_minute': a['end'],
        'subject_id': mapping[a['subject']],
        'kind': a['kind'],
        'title': a['title'],
        'semester': a['semester'],
        'notes': '',
        'created_at': now,
      };
      final related = localAssessments.where(
        (r) =>
            r['day'] == row['day'] &&
            r['subject_id'] == row['subject_id'] &&
            ((r['from_minute'] == row['from_minute'] &&
                    r['to_minute'] == row['to_minute']) ||
                (r['title'] as String).trim().toLowerCase() ==
                    (row['title'] as String).trim().toLowerCase()),
      );
      if (related.isNotEmpty) {
        skipped++;
        if (!related.any(
          (r) => const [
            'day',
            'from_minute',
            'to_minute',
            'subject_id',
            'kind',
            'title',
            'semester',
          ].every((k) => r[k] == row[k]),
        )) {
          conflicts.add(row['title'] as String);
        }
        continue;
      }
      newAssessments++;
      localAssessments.add(row);
      if (write) await txn.insert('school_assessments', row);
    }
    return SchoolShareReview(
      package: package,
      accountScope: accountScope,
      fingerprint: fingerprint,
      newSubjects: added,
      existingSubjects: existing,
      newAssessments: newAssessments,
      skippedAssessments: skipped,
      newTimetable: newTimetable,
      conflicts: List.unmodifiable(conflicts),
    );
  }
}
