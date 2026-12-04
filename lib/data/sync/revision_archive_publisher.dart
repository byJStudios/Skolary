import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/sync_revision.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_transport.dart';

enum RevisionArchiveStatus {
  complete,
  reviewRequired,
  stale,
  unconfirmed,
  blocked,
  busy,
}

/// Copy-only, immutable history archive. An exact reviewed checkpoint is
/// mandatory. An ambiguous write is reconciled by readback, never replayed
/// by this journal. The live graph remains entirely intact.
class RevisionArchivePublisher {
  RevisionArchivePublisher({
    required this.cloud,
    required this.guarded,
    required this.storage,
    required this.inspect,
    required this.active,
  });
  final RevisionArchiveCloud cloud;
  final RevisionTransport guarded;
  final SqliteSyncStorage storage;
  final Future<RevisionCheckpointReview> Function() inspect;
  final bool Function() active;
  bool _busy = false;

  bool get _active => active() && guarded.active();
  void _requireActive() {
    if (!_active) throw StateError('Archive session ended.');
  }

  Future<bool> _current(RevisionHistoryCheckpoint expected) async {
    _requireActive();
    final review = await inspect();
    _requireActive();
    return review.status == RevisionCheckpointStatus.ready &&
        review.checkpoint?.encode() == expected.encode();
  }

  /// Verification is read-only and requires all exact archive objects.
  Future<bool> verify(RevisionHistoryCheckpoint checkpoint) async {
    _requireActive();
    if (checkpoint.tenant != guarded.tenantId ||
        checkpoint.user != guarded.user) {
      return false;
    }
    final index = await cloud.readArchivedIndex(checkpoint.id);
    if (index?.encode() != checkpoint.encode()) return false;
    final copies = <SyncRevision>[];
    for (final id in checkpoint.sizes.keys) {
      final revision = await cloud.readArchivedRevision(id);
      _requireActive();
      if (revision == null || revision.byteLength != checkpoint.sizes[id]) {
        return false;
      }
      copies.add(revision);
    }
    return checkpoint.verifyArchive(copies) &&
        (await cloud.readArchivedIndex(checkpoint.id))?.encode() ==
            checkpoint.encode() &&
        _active;
  }

  Future<RevisionArchiveStatus> publish(
    RevisionHistoryCheckpoint approved,
  ) async {
    if (_busy) return RevisionArchiveStatus.busy;
    if (!_active ||
        approved.tenant != guarded.tenantId ||
        approved.user != guarded.user) {
      return RevisionArchiveStatus.reviewRequired;
    }
    _busy = true;
    try {
      if (!await _current(approved)) return RevisionArchiveStatus.stale;
      final scope = storage.scope;
      final raw = await storage.readBase(scope);
      final lineage = RevisionReplicaLineage.decode(raw);
      if (lineage.base != approved.head ||
          await storage.readPendingWrite(scope) != null ||
          await storage.migrationFrozen(scope)) {
        return RevisionArchiveStatus.stale;
      }
      final graph = await guarded.load(previouslySeen: lineage.seen);
      final source = [for (final id in graph.ids) graph[id]!];
      if (!approved.verifyArchive(source)) return RevisionArchiveStatus.stale;

      // A published index is not permission to repair a damaged archive.
      final existing = await cloud.readArchivedIndex(approved.id);
      if (existing != null) {
        if (existing.encode() != approved.encode() || !await verify(approved)) {
          return RevisionArchiveStatus.blocked;
        }
        return await _current(approved)
            ? RevisionArchiveStatus.complete
            : RevisionArchiveStatus.stale;
      }

      // Preflight every copy before dispatching anything. A missing object
      // with a consumed claim or insufficient journal capacity must not
      // leave additional partially published history behind.
      final missing = <String>{};
      for (final id in approved.sizes.keys) {
        _requireActive();
        final copy = await cloud.readArchivedRevision(id);
        if (copy == null) {
          missing.add(id);
        } else if (copy.raw != graph[id]!.raw) {
          return RevisionArchiveStatus.blocked;
        }
      }
      if (!await storage.canClaimArchiveAttempts(
        scope,
        missing,
        approved.id,
        expectedBase: raw,
      )) {
        return RevisionArchiveStatus.unconfirmed;
      }
      if (!await _current(approved)) return RevisionArchiveStatus.stale;
      for (final id in missing) {
        _requireActive();
        final revision = graph[id]!;
        var copy = await cloud.readArchivedRevision(id);
        if (copy == null) {
          if (!await storage.claimArchiveAttempt(
            scope,
            'revision',
            id,
            expectedBase: raw,
          )) {
            return RevisionArchiveStatus.unconfirmed;
          }
          _requireActive();
          try {
            await cloud.createArchivedRevision(revision);
          } catch (_) {
            // The response can be lost after the immutable file committed.
          }
          _requireActive();
          copy = await cloud.readArchivedRevision(id);
        }
        if (copy == null) return RevisionArchiveStatus.unconfirmed;
        if (copy.raw != revision.raw) return RevisionArchiveStatus.blocked;
      }

      if (!await _current(approved)) return RevisionArchiveStatus.stale;
      var index = await cloud.readArchivedIndex(approved.id);
      if (index == null) {
        if (!await storage.claimArchiveAttempt(
          scope,
          'index',
          approved.id,
          expectedBase: raw,
        )) {
          return RevisionArchiveStatus.unconfirmed;
        }
        _requireActive();
        try {
          await cloud.createArchivedIndex(approved);
        } catch (_) {}
        _requireActive();
        index = await cloud.readArchivedIndex(approved.id);
      }
      if (index == null) return RevisionArchiveStatus.unconfirmed;
      if (index.encode() != approved.encode() || !await verify(approved)) {
        return RevisionArchiveStatus.blocked;
      }
      return await _current(approved)
          ? RevisionArchiveStatus.complete
          : RevisionArchiveStatus.stale;
    } catch (_) {
      return RevisionArchiveStatus.blocked;
    } finally {
      _busy = false;
    }
  }
}
