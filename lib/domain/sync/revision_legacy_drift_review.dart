import 'dart:convert';

import 'revision_migration_anchor.dart';
import 'revision_replica_lineage.dart';
import 'snapshot_merge.dart';
import 'snapshot_protocol.dart';
import 'sync_revision.dart';

enum RevisionLegacyDriftStatus {
  unchanged,
  metadataOnly,
  mergeCandidate,
  rowConflict,
  localDiverged,
  multipleRevisionHeads,
  legacyMissing,
  legacyEmpty,
  manifestChanged,
  blocked,
}

/// Read-only comparison of all three lineages after a late legacy write.
/// A candidate is NOT an authorized resolution: the immutable original
/// manifest and the freeze marker remain in force.
class RevisionLegacyDriftReview {
  const RevisionLegacyDriftReview(this.status, {this.ticket, this.candidate});
  final RevisionLegacyDriftStatus status;
  final String? ticket;
  final JStudiosV080Snapshot? candidate;

  static RevisionLegacyDriftReview compare({
    required RevisionMigrationAnchor anchor,
    required SyncRevisionGraph graph,
    required RevisionReplicaLineage lineage,
    required JStudiosV080Snapshot local,
    required ({String itemId, String etag, String raw})? legacy,
  }) {
    const blocked = RevisionLegacyDriftReview(
      RevisionLegacyDriftStatus.blocked,
    );
    if (!anchor.containsRoot(graph) ||
        !graph.ids.containsAll(lineage.seen) ||
        lineage.base == null ||
        graph[lineage.base!] == null) {
      return blocked;
    }
    if (legacy == null) {
      return const RevisionLegacyDriftReview(
        RevisionLegacyDriftStatus.legacyMissing,
      );
    }
    if (utf8.encode(legacy.raw).length > SyncRevision.maxBytes) return blocked;
    try {
      final current = RevisionMigrationAnchor.prepare(
        tenant: anchor.tenant,
        user: anchor.user,
        itemId: legacy.itemId,
        etag: legacy.etag,
        legacyRaw: legacy.raw,
      );
      final ticket = SyncRevision.digest(
        jsonEncode([
          anchor.encode(),
          current.anchor.encode(),
          lineage.encode(),
          graph.ids.toList()..sort(),
          local.fingerprint,
        ]),
      );
      RevisionLegacyDriftReview result(
        RevisionLegacyDriftStatus status, {
        JStudiosV080Snapshot? candidate,
      }) => RevisionLegacyDriftReview(
        status,
        ticket: ticket,
        candidate: candidate,
      );
      if (current.anchor.encode() == anchor.encode()) {
        return result(RevisionLegacyDriftStatus.unchanged);
      }
      if (current.anchor.fingerprint == anchor.fingerprint) {
        return result(RevisionLegacyDriftStatus.metadataOnly);
      }
      if (graph[lineage.base!]!.document.snapshot.fingerprint !=
          local.fingerprint) {
        return result(RevisionLegacyDriftStatus.localDiverged);
      }
      if (graph.heads.length != 1) {
        return result(RevisionLegacyDriftStatus.multipleRevisionHeads);
      }
      final merged = JStudiosV080SafeMerger.tryMerge(
        base: graph[anchor.rootId]!.document.snapshot,
        local: graph[graph.heads.single]!.document.snapshot,
        cloud: current.root.document.snapshot,
      );
      return merged == null
          ? result(RevisionLegacyDriftStatus.rowConflict)
          : result(RevisionLegacyDriftStatus.mergeCandidate, candidate: merged);
    } catch (_) {
      // An entirely empty legacy snapshot is never a candidate for deletion.
      try {
        final doc = JStudiosV080CloudDocument.parse(
          legacy.raw,
          anchor.tenant,
          anchor.user,
          JStudiosV080SafeMerger.keys.keys.toSet(),
        );
        if (doc.snapshot.isEmpty) {
          return const RevisionLegacyDriftReview(
            RevisionLegacyDriftStatus.legacyEmpty,
          );
        }
      } catch (_) {}
      return blocked;
    }
  }
}
