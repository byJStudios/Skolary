import 'dart:convert';

import 'snapshot_protocol.dart';

/// Three-way, row-identity merge. Returns null rather than guessing whenever
/// both devices changed the same row, IDs collide, or the baseline is missing.
/// SQL constraints/FKs must be validated separately before any cloud write.
class JStudiosV080SafeMerger {
  static const Map<String, List<String>> keys = {
    'subjects': ['id'],
    'grades': ['id'],
    'report_grades': ['subject_id', 'semester'],
    'attendance': ['id'],
    'school_schedule_templates': ['id'],
    'school_schedule_days': ['template_id', 'weekday'],
    'school_schedule_overrides': ['day'],
    'school_schedule_week_versions': [
      'template_id',
      'weekday',
      'effective_from',
    ],
    'school_schedule_history': ['id'],
    'school_subject_defaults': ['subject_id'],
    'school_subject_labels': ['subject_id'],
    'school_subject_colors': ['subject_id'],
    'school_absence_intervals': ['id'],
    'school_assessments': ['id'],
  };

  static String _key(Map<String, Object?> row, List<String> columns) {
    if (columns.any((name) => !row.containsKey(name) || row[name] == null)) {
      throw const FormatException(
        'Datensatz ohne vollständigen Primärschlüssel.',
      );
    }
    return jsonEncode([for (final name in columns) row[name]]);
  }

  static Map<String, Map<String, Object?>> _rows(
    List<Map<String, Object?>> rows,
    List<String> columns,
  ) {
    final index = <String, Map<String, Object?>>{};
    for (final row in rows) {
      final identity = _key(row, columns);
      if (index.containsKey(identity)) {
        throw const FormatException(
          'Doppelter Primärschlüssel im Sync-Datensatz.',
        );
      }
      index[identity] = row;
    }
    return index;
  }

  static bool _same(Map<String, Object?>? a, Map<String, Object?>? b) {
    if (a == null || b == null) {
      return a == null && b == null;
    }
    if (a.length != b.length || !a.keys.toSet().containsAll(b.keys)) {
      return false;
    }
    for (final key in a.keys) {
      if (a[key] != b[key]) {
        return false;
      }
    }
    return true;
  }

  static JStudiosV080Snapshot? tryMerge({
    required JStudiosV080Snapshot? base,
    required JStudiosV080Snapshot local,
    required JStudiosV080Snapshot cloud,
  }) {
    if (base == null ||
        base.tables.keys.toSet().difference(keys.keys.toSet()).isNotEmpty ||
        local.tables.length != keys.length ||
        !local.tables.keys.toSet().containsAll(keys.keys) ||
        cloud.tables.length != keys.length ||
        !cloud.tables.keys.toSet().containsAll(keys.keys) ||
        base.tables.length != keys.length ||
        !base.tables.keys.toSet().containsAll(keys.keys)) {
      return null;
    }
    try {
      final merged = <String, List<Map<String, Object?>>>{};
      for (final entry in keys.entries) {
        final original = _rows(base.tables[entry.key]!, entry.value);
        final left = _rows(local.tables[entry.key]!, entry.value);
        final right = _rows(cloud.tables[entry.key]!, entry.value);
        final all = <String>{...original.keys, ...left.keys, ...right.keys};
        final output = <Map<String, Object?>>[];
        for (final id in all) {
          final before = original[id];
          final a = left[id];
          final b = right[id];
          // Two independent INSERTs with the same primary key are distinct
          // user actions even when their contents happen to be identical.
          if (before == null && a != null && b != null) {
            return null;
          }
          final aChanged = !_same(before, a);
          final bChanged = !_same(before, b);
          if (aChanged && bChanged && !_same(a, b)) {
            // Also rejects two independently inserted records that collided
            // on their local integer IDs.
            return null;
          }
          final selected = aChanged
              ? a
              : bChanged
              ? b
              : before;
          if (selected != null) {
            output.add(Map<String, Object?>.from(selected));
          }
        }
        merged[entry.key] = output;
      }
      return JStudiosV080Snapshot(tables: merged);
    } on FormatException {
      return null;
    }
  }
}
