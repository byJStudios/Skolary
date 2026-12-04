import 'snapshot_protocol.dart';
import 'sync_revision.dart';

enum RevisionReplicaAction {
  idle,
  establishBase,
  appendLocal,
  receive,
  appendMerge,
  conflict,
  blocked,
}

/// Platform-independent decision only. No local or cloud mutations here.
/// A caller must persist the known revision IDs and base, validate the
/// selected snapshot and commit changes with a transaction guard.
class RevisionReplicaPlan {
  const RevisionReplicaPlan(
    this.action, {
    this.revision,
    this.snapshot,
    this.parent,
  });
  final RevisionReplicaAction action;
  final SyncRevision? revision;
  final JStudiosV080Snapshot? snapshot;
  final String? parent;

  static RevisionReplicaPlan choose({
    required SyncRevisionGraph graph,
    required JStudiosV080Snapshot local,
    required String? baseId,
  }) {
    final review = graph.review();
    if (review.status == RevisionReviewStatus.empty) {
      return RevisionReplicaPlan(
        baseId == null && local.isEmpty
            ? RevisionReplicaAction.idle
            : RevisionReplicaAction.blocked,
      );
    }
    final base = baseId == null ? null : graph[baseId];
    if (baseId != null && base == null) {
      return const RevisionReplicaPlan(RevisionReplicaAction.blocked);
    }
    if (base == null) {
      if (review.status != RevisionReviewStatus.singleHead) {
        return const RevisionReplicaPlan(RevisionReplicaAction.conflict);
      }
      final head = graph[review.heads.single]!;
      if (head.document.snapshot.fingerprint == local.fingerprint) {
        return RevisionReplicaPlan(
          RevisionReplicaAction.establishBase,
          parent: head.id,
        );
      }
      if (local.isEmpty) {
        return RevisionReplicaPlan(
          RevisionReplicaAction.receive,
          parent: head.id,
          snapshot: head.document.snapshot,
        );
      }
      return const RevisionReplicaPlan(RevisionReplicaAction.conflict);
    }
    if (!review.heads.any((id) => graph.ancestors(id).contains(base.id))) {
      return const RevisionReplicaPlan(RevisionReplicaAction.blocked);
    }
    if (base.document.snapshot.fingerprint != local.fingerprint) {
      if (local.isEmpty && !base.document.snapshot.isEmpty) {
        return const RevisionReplicaPlan(RevisionReplicaAction.conflict);
      }
      // A stale local change becomes a child of its actual ancestor,
      // never a replacement of a newer head. Conflict review follows.
      return RevisionReplicaPlan(
        RevisionReplicaAction.appendLocal,
        parent: base.id,
        snapshot: local,
      );
    }
    if (review.status == RevisionReviewStatus.conflict) {
      return const RevisionReplicaPlan(RevisionReplicaAction.conflict);
    }
    if (review.status == RevisionReviewStatus.mergeCandidate) {
      return RevisionReplicaPlan(
        RevisionReplicaAction.appendMerge,
        revision: graph.deterministicMerge(),
      );
    }
    final head = graph[review.heads.single]!;
    if (head.id == base.id) {
      return const RevisionReplicaPlan(RevisionReplicaAction.idle);
    }
    if (head.document.snapshot.fingerprint == local.fingerprint) {
      return RevisionReplicaPlan(
        RevisionReplicaAction.establishBase,
        parent: head.id,
      );
    }
    if (head.document.snapshot.isEmpty && !local.isEmpty) {
      return const RevisionReplicaPlan(RevisionReplicaAction.conflict);
    }
    return RevisionReplicaPlan(
      RevisionReplicaAction.receive,
      parent: head.id,
      snapshot: head.document.snapshot,
    );
  }
}
