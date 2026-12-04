import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'snapshot_merge.dart';
import 'snapshot_protocol.dart';

/// Immutable, account-bound revision. No timestamp or device determines
/// precedence. The filename is derived from the exact canonical payload.
class SyncRevision {
  SyncRevision._(
    this.id,
    this.parents,
    this.document,
    this.raw,
    this.byteLength,
  );
  final String id;
  final List<String> parents;
  final JStudiosV080CloudDocument document;
  final String raw;
  final int byteLength;
  static const maxBytes = 8 * 1024 * 1024;
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static String digest(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  String get filename => 'skolary-revision-v1-$id.json';

  static SyncRevision create(
    JStudiosV080CloudDocument document,
    Iterable<String> parents,
  ) {
    final ordered = parents.toSet().toList()..sort();
    final raw = jsonEncode({
      'format': 'skolary-revision-v1',
      'parents': ordered,
      'document': document.toJson(),
    });
    return parse(
      raw,
      expectedId: digest(raw),
      tenant: document.tenantId,
      user: document.userId,
      tables: JStudiosV080SafeMerger.keys.keys.toSet(),
    );
  }

  static SyncRevision parse(
    String raw, {
    required String expectedId,
    required String tenant,
    required String user,
    required Set<String> tables,
  }) {
    final length = utf8.encode(raw).length;
    if (length > maxBytes ||
        !_hash.hasMatch(expectedId) ||
        digest(raw) != expectedId) {
      throw const FormatException('Invalid revision digest or size.');
    }
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value.length != 3 ||
        value['format'] != 'skolary-revision-v1' ||
        value['parents'] is! List ||
        value['document'] is! String) {
      throw const FormatException('Invalid revision envelope.');
    }
    final list = value['parents'] as List;
    if (list.length > 2 ||
        list.any(
          (p) => p is! String || !_hash.hasMatch(p) || p == expectedId,
        )) {
      throw const FormatException('Invalid revision parents.');
    }
    final parents = list.cast<String>();
    final ordered = parents.toSet().toList()..sort();
    if (jsonEncode(ordered) != jsonEncode(parents)) {
      throw const FormatException('Noncanonical parents.');
    }
    final document = JStudiosV080CloudDocument.parse(
      value['document'] as String,
      tenant,
      user,
      tables,
    );
    final canonical = jsonEncode({
      'format': 'skolary-revision-v1',
      'parents': ordered,
      'document': document.toJson(),
    });
    if (canonical != raw) throw const FormatException('Noncanonical revision.');
    return SyncRevision._(
      expectedId,
      List.unmodifiable(ordered),
      document,
      raw,
      length,
    );
  }
}

enum RevisionReviewStatus { empty, singleHead, mergeCandidate, conflict }

class RevisionReview {
  const RevisionReview(this.status, this.heads, {this.snapshot, this.ancestor});
  final RevisionReviewStatus status;
  final List<String> heads;
  final JStudiosV080Snapshot? snapshot;
  final String? ancestor;
}

/// Complete, bounded graph only. Missing ancestors, multiple roots,
/// duplicate files and previously seen revisions disappearing fail closed.
class SyncRevisionGraph {
  SyncRevisionGraph(
    Iterable<SyncRevision> revisions, {
    required String tenant,
    required String user,
    Set<String> previouslySeen = const {},
  }) {
    for (final item in revisions) {
      if (_nodes.length >= maxRevisions || _nodes.containsKey(item.id)) {
        throw const FormatException('Duplicate or excessive revisions.');
      }
      if (item.document.tenantId != tenant || item.document.userId != user) {
        throw const FormatException('Wrong revision account.');
      }
      _historyBytes += item.byteLength;
      if (_historyBytes > maxHistoryBytes) {
        throw const FormatException('Revision history exceeds preview limit.');
      }
      _nodes[item.id] = item;
    }
    if (!_nodes.keys.toSet().containsAll(previouslySeen)) {
      throw const FormatException('Previously observed revision disappeared.');
    }
    if (_nodes.isEmpty) {
      _heads = const [];
      return;
    }
    final roots = _nodes.values.where((r) => r.parents.isEmpty).toList();
    if (roots.length != 1) {
      throw const FormatException('Expected one revision root.');
    }
    final referenced = <String>{};
    for (final revision in _nodes.values) {
      for (final parent in revision.parents) {
        if (!_nodes.containsKey(parent)) {
          throw const FormatException('Missing parent.');
        }
        referenced.add(parent);
      }
    }
    // Kahn-style validation avoids unbounded recursion.
    final visited = <String>{};
    while (visited.length < _nodes.length) {
      final ready = _nodes.values
          .where(
            (r) => !visited.contains(r.id) && visited.containsAll(r.parents),
          )
          .toList();
      if (ready.isEmpty) throw const FormatException('Revision cycle.');
      visited.addAll(ready.map((r) => r.id));
    }
    _heads = List.unmodifiable(
      _nodes.keys.where((id) => !referenced.contains(id)).toList()..sort(),
    );
  }
  static const maxRevisions = 512;
  static const maxHistoryBytes = 64 * 1024 * 1024;
  // Reserve room for concurrent in-flight revisions. This is NOT a global
  // distributed lock; a checkpoint protocol is still required for retention.
  static const reservedRevisions = 8;
  static const reservedBytes = SyncRevision.maxBytes;
  int _historyBytes = 0;
  int get historyBytes => _historyBytes;
  int get revisionCount => _nodes.length;
  bool get nearCapacity =>
      revisionCount * 5 >= maxRevisions * 4 ||
      historyBytes * 5 >= maxHistoryBytes * 4;

  bool canAppend(SyncRevision revision) {
    final existing = _nodes[revision.id];
    if (existing != null) return existing.raw == revision.raw;
    return revisionCount + 1 <= maxRevisions - reservedRevisions &&
        historyBytes + revision.byteLength <= maxHistoryBytes - reservedBytes;
  }

  final _nodes = <String, SyncRevision>{};
  late final List<String> _heads;
  Set<String> get ids => Set.unmodifiable(_nodes.keys);
  List<String> get heads => _heads;
  SyncRevision? operator [](String id) => _nodes[id];
  Set<String> ancestors(String id) {
    if (!_nodes.containsKey(id)) throw ArgumentError('Unknown revision.');
    final seen = <String>{};
    final stack = [id];
    while (stack.isNotEmpty) {
      final next = stack.removeLast();
      if (seen.add(next)) stack.addAll(_nodes[next]!.parents);
    }
    return seen;
  }

  /// Two clients evaluating the same independent branches generate
  /// byte-identical merge revisions, not two competing merge commits.
  SyncRevision deterministicMerge() {
    final reviewed = review();
    if (reviewed.status != RevisionReviewStatus.mergeCandidate) {
      throw StateError('No automatic merge.');
    }
    final a = _nodes[heads[0]]!.document;
    final b = _nodes[heads[1]]!.document;
    final latest = a.writtenAt.isAfter(b.writtenAt) ? a.writtenAt : b.writtenAt;
    return SyncRevision.create(
      JStudiosV080CloudDocument(
        tenantId: a.tenantId,
        userId: a.userId,
        snapshot: reviewed.snapshot!,
        writer: 'skolary-deterministic-merge-v1',
        writtenAt: latest,
      ),
      heads,
    );
  }

  RevisionReview review() {
    if (heads.isEmpty) {
      return const RevisionReview(RevisionReviewStatus.empty, []);
    }
    if (heads.length == 1) {
      return RevisionReview(
        RevisionReviewStatus.singleHead,
        heads,
        snapshot: _nodes[heads.single]!.document.snapshot,
      );
    }
    if (heads.length != 2) {
      return RevisionReview(RevisionReviewStatus.conflict, heads);
    }
    final common = ancestors(heads[0]).intersection(ancestors(heads[1]));
    // Common ancestors are ancestry-closed; remove direct parents of
    // other common nodes rather than recomputing transitive closure.
    final maximal = common.difference({
      for (final id in common) ..._nodes[id]!.parents,
    }).toList();
    if (maximal.length != 1) {
      return RevisionReview(RevisionReviewStatus.conflict, heads);
    }
    final base = maximal.single;
    final merged = JStudiosV080SafeMerger.tryMerge(
      base: _nodes[base]!.document.snapshot,
      local: _nodes[heads[0]]!.document.snapshot,
      cloud: _nodes[heads[1]]!.document.snapshot,
    );
    if (merged == null) {
      return RevisionReview(
        RevisionReviewStatus.conflict,
        heads,
        ancestor: base,
      );
    }
    return RevisionReview(
      RevisionReviewStatus.mergeCandidate,
      heads,
      snapshot: merged,
      ancestor: base,
    );
  }
}
