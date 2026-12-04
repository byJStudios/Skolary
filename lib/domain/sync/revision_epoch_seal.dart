import 'dart:convert';

import 'revision_history_checkpoint.dart';
import 'snapshot_merge.dart';
import 'snapshot_protocol.dart';
import 'sync_revision.dart';

/// Immutable proposal for the next generation. A single fixed predecessor
/// seal slot arbitrates competing proposals; content hashes bind both graphs.
class RevisionEpochSeal {
  const RevisionEpochSeal._(this.checkpoint, this.successorRoot);
  final RevisionHistoryCheckpoint checkpoint;
  final String successorRoot;
  String get tenant => checkpoint.tenant;
  String get user => checkpoint.user;
  String get predecessor => checkpoint.root;
  String get id => SyncRevision.digest(encode());

  static SyncRevision deriveRoot(
    RevisionHistoryCheckpoint checkpoint,
    SyncRevision head,
  ) {
    if (head.id != checkpoint.head ||
        head.document.tenantId != checkpoint.tenant ||
        head.document.userId != checkpoint.user ||
        head.document.snapshot.fingerprint != checkpoint.fingerprint) {
      throw const FormatException('Foreign epoch head.');
    }
    return SyncRevision.create(
      JStudiosV080CloudDocument(
        tenantId: checkpoint.tenant,
        userId: checkpoint.user,
        snapshot: head.document.snapshot,
        writer: 'skolary-epoch-root-v1:${checkpoint.id}',
        writtenAt: head.document.writtenAt,
      ),
      const [],
    );
  }

  static RevisionEpochSeal prepare(
    RevisionHistoryCheckpoint checkpoint,
    SyncRevisionGraph graph,
  ) {
    if (!checkpoint.verifyArchive(graph.ids.map((id) => graph[id]!))) {
      throw const FormatException('Predecessor does not match checkpoint.');
    }
    return RevisionEpochSeal._(
      checkpoint,
      deriveRoot(checkpoint, graph[checkpoint.head]!).id,
    );
  }

  String encode() => jsonEncode({
    'format': 'skolary-epoch-seal-v1',
    'checkpointId': checkpoint.id,
    'checkpoint': checkpoint.encode(),
    'successorRoot': successorRoot,
  });

  static RevisionEpochSeal decode(
    String raw, {
    required String tenant,
    required String user,
    required String predecessor,
  }) {
    if (utf8.encode(raw).length > 256 * 1024) {
      throw const FormatException('Oversized epoch seal.');
    }
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 4 ||
        v['format'] != 'skolary-epoch-seal-v1' ||
        v['checkpointId'] is! String ||
        v['checkpoint'] is! String ||
        v['successorRoot'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(v['successorRoot'] as String)) {
      throw const FormatException('Invalid epoch seal.');
    }
    final cp = RevisionHistoryCheckpoint.decode(
      v['checkpoint'] as String,
      tenant: tenant,
      user: user,
      expectedId: v['checkpointId'] as String,
    );
    final seal = RevisionEpochSeal._(cp, v['successorRoot'] as String);
    if (cp.root != predecessor ||
        cp.root == seal.successorRoot ||
        cp.sizes.containsKey(seal.successorRoot) ||
        seal.encode() != raw) {
      throw const FormatException('Invalid epoch lineage.');
    }
    return seal;
  }

  /// Validates the archived predecessor before deriving the sole admissible
  /// new root. No timestamp from the current client affects the result.
  SyncRevision verifiedRoot(Iterable<SyncRevision> archive) {
    final copies = archive.toList(growable: false);
    if (!checkpoint.verifyArchive(copies)) {
      throw const FormatException('Archive incomplete.');
    }
    final head = copies.singleWhere((r) => r.id == checkpoint.head);
    final root = deriveRoot(checkpoint, head);
    if (root.id != successorRoot) {
      throw const FormatException('Epoch root mismatch.');
    }
    return root;
  }
}

enum EpochPredecessorStatus { exact, lateChanges, blocked }

class EpochPredecessorReview {
  const EpochPredecessorReview(this.status, {this.lateIds = const {}});
  final EpochPredecessorStatus status;
  final Set<String> lateIds;
  static EpochPredecessorReview inspect(
    RevisionEpochSeal seal,
    SyncRevisionGraph graph,
  ) {
    final cp = seal.checkpoint;
    if (!graph.ids.containsAll(cp.sizes.keys) ||
        !cp.verifyArchive(cp.sizes.keys.map((id) => graph[id]!))) {
      return const EpochPredecessorReview(EpochPredecessorStatus.blocked);
    }
    final late = graph.ids.difference(cp.sizes.keys.toSet());
    return EpochPredecessorReview(
      late.isEmpty
          ? EpochPredecessorStatus.exact
          : EpochPredecessorStatus.lateChanges,
      lateIds: Set.unmodifiable(late),
    );
  }
}

enum EpochCarryStatus {
  unchanged,
  receiveReady,
  mergeCandidate,
  conflict,
  pending,
  blocked,
}

/// Read-only three-way carry review. An offline device's old base can differ
/// from the sealed head. Never assume its local snapshot belongs to that head.
class EpochCarryReview {
  const EpochCarryReview(this.status, {this.candidate, this.ticket});
  final EpochCarryStatus status;
  final JStudiosV080Snapshot? candidate;
  final String? ticket;
  static EpochCarryReview inspect({
    required RevisionEpochSeal seal,
    required SyncRevisionGraph predecessor,
    required SyncRevisionGraph successor,
    required String oldBase,
    required Set<String> seen,
    required JStudiosV080Snapshot local,
    required bool hasPending,
  }) {
    if (hasPending) return const EpochCarryReview(EpochCarryStatus.pending);
    final old = predecessor[oldBase];
    final root = successor[seal.successorRoot];
    if (EpochPredecessorReview.inspect(seal, predecessor).status !=
            EpochPredecessorStatus.exact ||
        !seal.checkpoint.sizes.keys.toSet().containsAll(seen) ||
        root == null ||
        root.parents.isNotEmpty ||
        root.raw !=
            RevisionEpochSeal.deriveRoot(
              seal.checkpoint,
              predecessor[seal.checkpoint.head]!,
            ).raw ||
        successor.heads.length != 1) {
      return const EpochCarryReview(EpochCarryStatus.blocked);
    }
    final head = successor[successor.heads.single]!;
    if (head.document.tenantId != seal.tenant ||
        head.document.userId != seal.user) {
      return const EpochCarryReview(EpochCarryStatus.blocked);
    }
    // A genuinely empty joined device has no applied base. Do not invent
    // an ancestor or mark any remote snapshot as locally applied.
    if (oldBase.isEmpty) {
      if (!local.isEmpty ||
          seen.length != seal.checkpoint.sizes.length ||
          !seen.contains(seal.predecessor)) {
        return const EpochCarryReview(EpochCarryStatus.blocked);
      }
      return EpochCarryReview(
        EpochCarryStatus.receiveReady,
        candidate: head.document.snapshot,
        ticket: SyncRevision.digest(
          jsonEncode({
            'seal': seal.id,
            'base': null,
            'seen': seen.toList()..sort(),
            'local': local.fingerprint,
            'head': head.id,
          }),
        ),
      );
    }
    if (old == null ||
        !seal.checkpoint.sizes.containsKey(oldBase) ||
        !seen.contains(oldBase)) {
      return const EpochCarryReview(EpochCarryStatus.blocked);
    }
    // An unexpectedly empty database is not an explicit mass deletion.
    if (local.isEmpty && !old.document.snapshot.isEmpty) {
      return const EpochCarryReview(EpochCarryStatus.conflict);
    }
    final merged = JStudiosV080SafeMerger.tryMerge(
      base: old.document.snapshot,
      local: local,
      cloud: head.document.snapshot,
    );
    if (merged == null) {
      return const EpochCarryReview(EpochCarryStatus.conflict);
    }
    final ticket = SyncRevision.digest(
      jsonEncode({
        'seal': seal.id,
        'base': oldBase,
        'seen': seen.toList()..sort(),
        'local': local.fingerprint,
        'head': head.id,
        'candidate': merged.fingerprint,
      }),
    );
    return EpochCarryReview(
      merged.fingerprint == local.fingerprint &&
              merged.fingerprint == head.document.snapshot.fingerprint
          ? EpochCarryStatus.unchanged
          : EpochCarryStatus.mergeCandidate,
      candidate: merged,
      ticket: ticket,
    );
  }
}

enum EpochLateStatus { none, mergeCandidate, conflict, blocked }

/// Read-only reconciliation of a late predecessor branch against the
/// successor. This is diagnostic only: a ticket cannot clear a fence,
/// publish a revision or overwrite a local snapshot.
class EpochLateReview {
  const EpochLateReview(
    this.status, {
    this.candidate,
    this.ticket,
    this.lateIds = const {},
  });
  final EpochLateStatus status;
  final JStudiosV080Snapshot? candidate;
  final String? ticket;
  final Set<String> lateIds;
  static EpochLateReview inspect({
    required RevisionEpochSeal seal,
    required SyncRevisionGraph predecessor,
    required SyncRevisionGraph successor,
  }) {
    final old = EpochPredecessorReview.inspect(seal, predecessor);
    if (old.status == EpochPredecessorStatus.blocked) {
      return const EpochLateReview(EpochLateStatus.blocked);
    }
    if (old.status == EpochPredecessorStatus.exact) {
      return const EpochLateReview(EpochLateStatus.none);
    }
    final sealedHead = predecessor[seal.checkpoint.head]!;
    final root = successor[seal.successorRoot];
    if (root == null ||
        root.raw !=
            RevisionEpochSeal.deriveRoot(seal.checkpoint, sealedHead).raw ||
        successor.heads.length != 1) {
      return EpochLateReview(EpochLateStatus.blocked, lateIds: old.lateIds);
    }
    final reviewed = predecessor.review();
    // Require a known sealed ancestor for each late head. Branches that
    // forked before the sealed head need a separate explicit review.
    if (!predecessor.heads.every(
          (id) => predecessor.ancestors(id).contains(sealedHead.id),
        ) ||
        reviewed.snapshot == null) {
      return EpochLateReview(EpochLateStatus.conflict, lateIds: old.lateIds);
    }
    final next = successor[successor.heads.single]!;
    if (next.document.tenantId != seal.tenant ||
        next.document.userId != seal.user) {
      return EpochLateReview(EpochLateStatus.blocked, lateIds: old.lateIds);
    }
    final merged = JStudiosV080SafeMerger.tryMerge(
      base: sealedHead.document.snapshot,
      local: reviewed.snapshot!,
      cloud: next.document.snapshot,
    );
    if (merged == null) {
      return EpochLateReview(EpochLateStatus.conflict, lateIds: old.lateIds);
    }
    final ticket = SyncRevision.digest(
      jsonEncode({
        'seal': seal.id,
        'late': old.lateIds.toList()..sort(),
        'predecessorHeads': predecessor.heads,
        'successorHead': next.id,
        'candidate': merged.fingerprint,
      }),
    );
    return EpochLateReview(
      EpochLateStatus.mergeCandidate,
      candidate: merged,
      ticket: ticket,
      lateIds: old.lateIds,
    );
  }
}
