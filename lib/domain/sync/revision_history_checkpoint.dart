import 'dart:convert';

import 'revision_migration_anchor.dart';
import 'revision_genesis_anchor.dart';
import 'revision_replica_lineage.dart';
import 'snapshot_protocol.dart';
import 'sync_revision.dart';

enum RevisionCheckpointStatus { ready, unsettled, blocked }

class RevisionCheckpointReview {
  const RevisionCheckpointReview(this.status, {this.checkpoint});
  final RevisionCheckpointStatus status;
  final RevisionHistoryCheckpoint? checkpoint;

  /// A checkpoint is prepared only at a fully observed, settled single head.
  /// It is not a deletion permit, a new epoch, or an uploaded checkpoint.
  static RevisionCheckpointReview inspect({
    required RevisionMigrationAnchor anchor,
    required SyncRevisionGraph graph,
    required RevisionReplicaLineage lineage,
    required JStudiosV080Snapshot local,
    required bool hasPending,
  }) => _inspect(
    tenant: anchor.tenant,
    user: anchor.user,
    root: anchor.rootId,
    rootVerified: anchor.containsRoot(graph),
    graph: graph,
    lineage: lineage,
    local: local,
    hasPending: hasPending,
  );

  static RevisionCheckpointReview inspectGenesis({
    required RevisionGenesisAnchor anchor,
    required SyncRevisionGraph graph,
    required RevisionReplicaLineage lineage,
    required JStudiosV080Snapshot local,
    required bool hasPending,
  }) => _inspect(
    tenant: anchor.tenant,
    user: anchor.user,
    root: anchor.rootId,
    rootVerified: anchor.containsRoot(graph),
    graph: graph,
    lineage: lineage,
    local: local,
    hasPending: hasPending,
  );

  /// Successor checkpoint review. The caller must supply the exact root
  /// already verified against the original anchor and the adopted chain.
  /// This operation only prepares an index; it cannot grant publication.
  static RevisionCheckpointReview inspectVerifiedRoot({
    required SyncRevision verifiedRoot,
    required SyncRevisionGraph graph,
    required RevisionReplicaLineage lineage,
    required JStudiosV080Snapshot local,
    required bool hasPending,
  }) => _inspect(
    tenant: verifiedRoot.document.tenantId,
    user: verifiedRoot.document.userId,
    root: verifiedRoot.id,
    rootVerified:
        verifiedRoot.parents.isEmpty &&
        graph[verifiedRoot.id]?.raw == verifiedRoot.raw,
    graph: graph,
    lineage: lineage,
    local: local,
    hasPending: hasPending,
  );

  static RevisionCheckpointReview _inspect({
    required String tenant,
    required String user,
    required String root,
    required bool rootVerified,
    required SyncRevisionGraph graph,
    required RevisionReplicaLineage lineage,
    required JStudiosV080Snapshot local,
    required bool hasPending,
  }) {
    if (!rootVerified || !graph.ids.containsAll(lineage.seen)) {
      return const RevisionCheckpointReview(RevisionCheckpointStatus.blocked);
    }
    if (hasPending ||
        graph.heads.length != 1 ||
        lineage.base != graph.heads.single ||
        !lineage.seen.containsAll(graph.ids) ||
        graph[graph.heads.single]!.document.snapshot.fingerprint !=
            local.fingerprint) {
      return const RevisionCheckpointReview(RevisionCheckpointStatus.unsettled);
    }
    return RevisionCheckpointReview(
      RevisionCheckpointStatus.ready,
      checkpoint: RevisionHistoryCheckpoint._fromGraph(
        tenant,
        user,
        root,
        graph,
      ),
    );
  }
}

/// Canonical, content-addressed index of the complete history to archive.
/// Verification requires every exact immutable revision, not just a snapshot.
/// No history deletion or upload is implemented here.
class RevisionHistoryCheckpoint {
  RevisionHistoryCheckpoint._(
    this.tenant,
    this.user,
    this.root,
    this.head,
    this.fingerprint,
    Map<String, int> sizes,
  ) : sizes = Map.unmodifiable(sizes);
  final String tenant, user, root, head, fingerprint;
  final Map<String, int> sizes;
  int get bytes => sizes.values.fold(0, (a, b) => a + b);
  String get id => SyncRevision.digest(encode());

  static RevisionHistoryCheckpoint _fromGraph(
    String tenant,
    String user,
    String root,
    SyncRevisionGraph graph,
  ) {
    final head = graph.heads.single;
    return RevisionHistoryCheckpoint._(
      tenant,
      user,
      root,
      head,
      graph[head]!.document.snapshot.fingerprint,
      {
        for (final id in (graph.ids.toList()..sort()))
          id: graph[id]!.byteLength,
      },
    );
  }

  String encode() => jsonEncode({
    'format': 'skolary-history-checkpoint-v1',
    'tenant': tenant,
    'user': user,
    'root': root,
    'head': head,
    'fingerprint': fingerprint,
    'sizes': {for (final id in (sizes.keys.toList()..sort())) id: sizes[id]},
  });

  static RevisionHistoryCheckpoint decode(
    String raw, {
    required String tenant,
    required String user,
    required String expectedId,
  }) {
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (utf8.encode(raw).length > 128 * 1024 ||
        SyncRevision.digest(raw) != expectedId) {
      throw const FormatException('Checkpoint digest or size mismatch.');
    }
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 7 ||
        v['format'] != 'skolary-history-checkpoint-v1' ||
        tenant.isEmpty ||
        user.isEmpty ||
        v['tenant'] != tenant ||
        v['user'] != user ||
        [
          'root',
          'head',
          'fingerprint',
        ].any((k) => v[k] is! String || !hash.hasMatch(v[k] as String)) ||
        v['sizes'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid checkpoint.');
    }
    final entries = v['sizes'] as Map<String, dynamic>;
    if (entries.isEmpty ||
        entries.length > SyncRevisionGraph.maxRevisions ||
        !entries.containsKey(v['root']) ||
        !entries.containsKey(v['head']) ||
        entries.entries.any(
          (e) =>
              !hash.hasMatch(e.key) ||
              e.value is! int ||
              (e.value as int) <= 0 ||
              (e.value as int) > SyncRevision.maxBytes,
        )) {
      throw const FormatException('Invalid checkpoint index.');
    }
    final result = RevisionHistoryCheckpoint._(
      tenant,
      user,
      v['root'] as String,
      v['head'] as String,
      v['fingerprint'] as String,
      entries.cast<String, int>(),
    );
    if (result.bytes > SyncRevisionGraph.maxHistoryBytes ||
        result.encode() != raw) {
      throw const FormatException('Noncanonical checkpoint.');
    }
    return result;
  }

  /// Reject missing, extra, wrong-account, altered or noncanonical revisions.
  /// The archive is not verified until the caller supplies the full history.
  bool verifyArchive(Iterable<SyncRevision> revisions) {
    try {
      final graph = SyncRevisionGraph(
        revisions,
        tenant: tenant,
        user: user,
        previouslySeen: sizes.keys.toSet(),
      );
      return graph.ids.length == sizes.length &&
          graph.heads.length == 1 &&
          graph.heads.single == head &&
          graph[root]?.parents.isEmpty == true &&
          graph[head]?.document.snapshot.fingerprint == fingerprint &&
          graph.ids.every((id) => graph[id]!.byteLength == sizes[id]) &&
          graph.ancestors(head).length == sizes.length;
    } catch (_) {
      return false;
    }
  }
}
