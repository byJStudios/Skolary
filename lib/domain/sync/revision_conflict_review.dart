import 'dart:convert';

import 'snapshot_merge.dart';
import 'snapshot_protocol.dart';
import 'sync_revision.dart';

enum RevisionConflictChoice { first, second }

class RevisionRowConflict {
  const RevisionRowConflict({
    required this.key,
    required this.table,
    required this.identity,
    required this.base,
    required this.first,
    required this.second,
  });
  final String key, table, identity;
  final Map<String, Object?>? base, first, second;
}

/// Explicit row-level review. Independent edits are always preserved;
/// every conflicting row requires an explicit choice, including deletes
/// and concurrent inserts with the same integer primary key.
class RevisionConflictReview {
  RevisionConflictReview._(
    this.heads,
    this.ancestor,
    this.ticket,
    this.conflicts,
    this._independent,
    this._first,
    this._second,
  );
  final List<String> heads;
  final String ancestor, ticket;
  final List<RevisionRowConflict> conflicts;
  final Map<String, List<Map<String, Object?>>> _independent;
  final SyncRevision _first, _second;

  static Map<String, Map<String, Object?>> _index(
    List<Map<String, Object?>> rows,
    List<String> keys,
  ) {
    final result = <String, Map<String, Object?>>{};
    for (final row in rows) {
      if (keys.any((k) => row[k] == null)) {
        throw const FormatException('Missing row identity.');
      }
      final id = jsonEncode([for (final key in keys) row[key]]);
      if (result.containsKey(id)) {
        throw const FormatException('Duplicate row identity.');
      }
      result[id] = row;
    }
    return result;
  }

  static bool _same(Map<String, Object?>? a, Map<String, Object?>? b) {
    if (a == null || b == null) return a == b;
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && a[k] == b[k]);
  }

  static RevisionConflictReview? fromGraph(SyncRevisionGraph graph) {
    final plan = graph.review();
    if (plan.status != RevisionReviewStatus.conflict ||
        plan.heads.length != 2 ||
        plan.ancestor == null) {
      return null;
    }
    final left = graph[plan.heads[0]]!, right = graph[plan.heads[1]]!;
    final base = graph[plan.ancestor!]!;
    final conflicts = <RevisionRowConflict>[];
    final independent = <String, List<Map<String, Object?>>>{};
    try {
      for (final entry in JStudiosV080SafeMerger.keys.entries) {
        final table = entry.key;
        final before = _index(
          base.document.snapshot.tables[table]!,
          entry.value,
        );
        final a = _index(left.document.snapshot.tables[table]!, entry.value);
        final b = _index(right.document.snapshot.tables[table]!, entry.value);
        final ids = {...before.keys, ...a.keys, ...b.keys}.toList()..sort();
        final output = <Map<String, Object?>>[];
        for (final id in ids) {
          final o = before[id], x = a[id], y = b[id];
          final xChanged = !_same(o, x), yChanged = !_same(o, y);
          if ((o == null && x != null && y != null) ||
              (xChanged && yChanged && !_same(x, y))) {
            conflicts.add(
              RevisionRowConflict(
                key: jsonEncode([table, id]),
                table: table,
                identity: id,
                base: o,
                first: x,
                second: y,
              ),
            );
          } else {
            final row = xChanged
                ? x
                : yChanged
                ? y
                : o;
            if (row != null) output.add(row);
          }
        }
        independent[table] = output;
      }
    } catch (_) {
      return null;
    }
    if (conflicts.isEmpty) return null;
    final ticket = SyncRevision.digest(jsonEncode([plan.heads, plan.ancestor]));
    return RevisionConflictReview._(
      List.unmodifiable(plan.heads),
      plan.ancestor!,
      ticket,
      List.unmodifiable(conflicts),
      independent,
      left,
      right,
    );
  }

  SyncRevision resolve(Map<String, RevisionConflictChoice> choices) {
    final keys = conflicts.map((c) => c.key).toSet();
    if (choices.length != keys.length || !keys.containsAll(choices.keys)) {
      throw ArgumentError('Every conflicting row requires exactly one choice.');
    }
    final tables = {
      for (final entry in _independent.entries) entry.key: [...entry.value],
    };
    for (final conflict in conflicts) {
      final row = choices[conflict.key] == RevisionConflictChoice.first
          ? conflict.first
          : conflict.second;
      if (row != null) tables[conflict.table]!.add(row);
    }
    final a = _first.document, b = _second.document;
    return SyncRevision.create(
      JStudiosV080CloudDocument(
        tenantId: a.tenantId,
        userId: a.userId,
        snapshot: JStudiosV080Snapshot(tables: tables),
        writer: 'skolary-explicit-resolution-v1',
        writtenAt: a.writtenAt.isAfter(b.writtenAt) ? a.writtenAt : b.writtenAt,
      ),
      heads,
    );
  }
}
