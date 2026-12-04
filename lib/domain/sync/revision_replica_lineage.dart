import 'dart:convert';

import 'sync_revision.dart';

final _hash = RegExp(r'^[a-f0-9]{64}$');

Set<String> parseRevisionIds(Object? raw) {
  if (raw is! List ||
      raw.length > SyncRevisionGraph.maxRevisions ||
      raw.any((v) => v is! String || !_hash.hasMatch(v))) {
    throw const FormatException('Invalid observed revision set.');
  }
  final set = raw.cast<String>().toSet();
  if (set.length != raw.length) {
    throw const FormatException('Duplicate observed revision.');
  }
  return set;
}

/// Shared durable lineage format; migration and normal replication must
/// agree on the exact root/base and previously observed immutable IDs.
class RevisionReplicaLineage {
  RevisionReplicaLineage(this.base, Iterable<String> seen)
    : seen = Set.unmodifiable(seen) {
    if ((base != null && !this.seen.contains(base)) ||
        this.seen.length > SyncRevisionGraph.maxRevisions ||
        this.seen.any((id) => !_hash.hasMatch(id))) {
      throw const FormatException('Invalid replica base.');
    }
  }
  final String? base;
  final Set<String> seen;
  String encode() => jsonEncode({
    'format': 'skolary-replica-v1',
    'base': base,
    'seen': seen.toList()..sort(),
  });
  static RevisionReplicaLineage decode(String? raw) {
    if (raw == null) return RevisionReplicaLineage(null, []);
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value.length != 3 ||
        value['format'] != 'skolary-replica-v1' ||
        !value.containsKey('base') ||
        (value['base'] != null && value['base'] is! String)) {
      throw const FormatException('Invalid replica state.');
    }
    final result = RevisionReplicaLineage(
      value['base'] as String?,
      parseRevisionIds(value['seen']),
    );
    if (result.encode() != raw) {
      throw const FormatException('Noncanonical replica state.');
    }
    return result;
  }
}
