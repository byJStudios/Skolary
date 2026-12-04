import 'dart:convert';

import '../../domain/sync/revision_epoch_seal.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/sync_revision.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_transport.dart';
import 'revision_replica_service.dart';
import 'revision_startup_policy.dart';

enum EpochPublicationStatus {
  complete,
  carryPending,
  reviewRequired,
  stale,
  competingSeal,
  sealUnconfirmed,
  rootUnconfirmed,
  lateChanges,
  blocked,
  busy,
}

/// Verified generation transition. Account usage requires an independent
/// compile gate, exact approved scope and a live owner. Never deletes history.
class RevisionEpochPublisher {
  RevisionEpochPublisher({
    required this.predecessor,
    required this.archive,
    required this.cloud,
    required this.storage,
    required this.inspect,
    required this.authorized,
  }) {
    if (!predecessor.allowsSyntheticBootstrap) {
      throw ArgumentError('Epoch publication requires a synthetic workspace.');
    }
    _requireScope();
  }

  /// Explicit account preview only. The session retains ownership of the
  /// transport and must supply a manifest-guarded predecessor, not a replica
  /// fence (read-only verification must remain possible after sealing).
  RevisionEpochPublisher.accountPreview({
    required this.predecessor,
    required this.archive,
    required this.cloud,
    required this.storage,
    required this.inspect,
    required this.authorized,
  }) {
    if (!accountPreviewEnabled ||
        predecessor.allowsSyntheticBootstrap ||
        'school_${storage.scope}.sqlite' !=
            RevisionStartupPolicy.approvedScope ||
        !_active) {
      throw UnsupportedError('Account epoch preview disabled.');
    }
    _requireScope();
  }

  static const accountPreviewEnabled =
      bool.fromEnvironment('SKOLARY_REVISION_EPOCH_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_ACCOUNT_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_STORAGE_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_WRITE_PREVIEW') &&
      !bool.fromEnvironment('SKOLARY_REVISION_PREFLIGHT_ONLY');

  void _requireScope() {
    if (!storage.isRevisionStore ||
        JStudiosSchoolRepository.scopedFileName(
              predecessor.tenantId,
              predecessor.user,
            ) !=
            'school_${storage.scope}.sqlite') {
      throw ArgumentError('Foreign epoch workspace.');
    }
  }

  final RevisionTransport predecessor;
  final RevisionArchiveCloud archive;
  final RevisionEpochCloud cloud;
  final SqliteSyncStorage storage;
  final Future<RevisionCheckpointReview> Function() inspect;
  final bool Function() authorized;
  bool _busy = false;
  bool get _active => authorized() && predecessor.active();
  void _requireActive() {
    if (!_active) throw StateError('Epoch authorization ended.');
  }

  /// Full exact archive readback, not merely an index or snapshot.
  Future<SyncRevision> verifiedRoot(RevisionEpochSeal seal) async {
    _requireActive();
    if (seal.tenant != predecessor.tenantId || seal.user != predecessor.user) {
      throw StateError('Foreign epoch seal.');
    }
    final cp = seal.checkpoint;
    if ((await archive.readArchivedIndex(cp.id))?.encode() != cp.encode()) {
      throw StateError('Missing epoch archive index.');
    }
    final copies = <SyncRevision>[];
    for (final id in cp.sizes.keys) {
      _requireActive();
      final item = await archive.readArchivedRevision(id);
      if (item == null || item.byteLength != cp.sizes[id]) {
        throw StateError('Incomplete epoch archive.');
      }
      copies.add(item);
    }
    final root = seal.verifiedRoot(copies);
    if ((await archive.readArchivedIndex(cp.id))?.encode() != cp.encode()) {
      throw StateError('Epoch archive changed.');
    }
    _requireActive();
    return root;
  }

  Future<RevisionEpochSeal?> prepare(RevisionHistoryCheckpoint approved) async {
    if (!_active) return null;
    try {
      final current = await inspect();
      if (current.status != RevisionCheckpointStatus.ready ||
          current.checkpoint?.encode() != approved.encode()) {
        return null;
      }
      final graph = await predecessor.load(
        previouslySeen: approved.sizes.keys.toSet(),
      );
      final seal = RevisionEpochSeal.prepare(approved, graph);
      await verifiedRoot(seal);
      _requireActive();
      return seal;
    } catch (_) {
      return null;
    }
  }

  Future<EpochPredecessorReview> inspectPredecessor(
    RevisionEpochSeal seal,
  ) async {
    _requireActive();
    final graph = await predecessor.load(
      previouslySeen: seal.checkpoint.sizes.keys.toSet(),
    );
    _requireActive();
    return EpochPredecessorReview.inspect(seal, graph);
  }

  /// Diagnostic only. Bind the review to the actual local lineage and
  /// both verified histories. Never import or reparent offline changes.
  Future<EpochCarryReview> inspectCarry(
    RevisionEpochSeal seal,
    JStudiosSchoolRepository repository,
  ) async {
    const blocked = EpochCarryReview(EpochCarryStatus.blocked);
    if (_busy ||
        !_active ||
        repository.accountScope != 'school_${storage.scope}.sqlite') {
      return blocked;
    }
    _busy = true;
    try {
      final scope = storage.scope;
      final raw = await storage.readBase(scope);
      if (raw == null || await storage.migrationFrozen(scope)) return blocked;
      final pending = await storage.readPendingWrite(scope);
      final lineage = RevisionReplicaLineage.decode(raw);
      final previous = await predecessor.load(previouslySeen: lineage.seen);
      final fence = EpochSuccessorFence(publisher: this, seal: seal);
      final next = await fence.load();
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final result = EpochCarryReview.inspect(
        seal: seal,
        predecessor: previous,
        successor: next,
        oldBase: lineage.base ?? '',
        seen: lineage.seen,
        local: local,
        hasPending: pending != null,
      );
      if (result.candidate != null) {
        await repository.validateBackupTables(
          result.candidate!.tables,
          expectedLocalFingerprint: local.fingerprint,
        );
      }
      final fresh = await fence.load(previouslySeen: next.ids);
      if (fresh.ids.length != next.ids.length ||
          await storage.readBase(scope) != raw ||
          await storage.readPendingWrite(scope) != pending ||
          JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                  .fingerprint !=
              local.fingerprint ||
          !_active) {
        return blocked;
      }
      return result;
    } catch (_) {
      return blocked;
    } finally {
      _busy = false;
    }
  }

  /// No import is permitted here. A clean local snapshot must already
  /// equal the verified successor head. Offline edits need an explicit carry
  /// review and are never silently reparented to an unrelated base.
  Future<EpochCarryStatus> adoptSettled(
    RevisionEpochSeal seal,
    JStudiosSchoolRepository repository, {
    String? expectedLocalFingerprint,
  }) async {
    if (_busy ||
        !_active ||
        repository.accountScope != 'school_${storage.scope}.sqlite') {
      return EpochCarryStatus.blocked;
    }
    _busy = true;
    try {
      final scope = storage.scope;
      final raw = await storage.readBase(scope);
      if (raw == null || await storage.migrationFrozen(scope)) {
        return EpochCarryStatus.blocked;
      }
      final lineage = RevisionReplicaLineage.decode(raw);
      final previous = await predecessor.load(previouslySeen: lineage.seen);
      final next = await EpochSuccessorFence(
        publisher: this,
        seal: seal,
      ).load();
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final review = EpochCarryReview.inspect(
        seal: seal,
        predecessor: previous,
        successor: next,
        oldBase: lineage.base ?? '',
        seen: lineage.seen,
        local: local,
        hasPending: await storage.readPendingWrite(scope) != null,
      );
      final receiveOnly = review.status == EpochCarryStatus.receiveReady;
      if (review.status != EpochCarryStatus.unchanged && !receiveOnly) {
        return review.status;
      }
      if (expectedLocalFingerprint != null &&
          local.fingerprint != expectedLocalFingerprint) {
        return EpochCarryStatus.blocked;
      }
      if (receiveOnly) {
        await repository.validateBackupTables(
          review.candidate!.tables,
          expectedLocalFingerprint: local.fingerprint,
        );
      }
      if (!_active ||
          await storage.readBase(scope) != raw ||
          await storage.readPendingWrite(scope) != null ||
          (await EpochSuccessorFence(
                publisher: this,
                seal: seal,
              ).load(previouslySeen: next.ids)).ids.length !=
              next.ids.length ||
          JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                  .fingerprint !=
              local.fingerprint) {
        return EpochCarryStatus.blocked;
      }
      _requireActive();
      await storage.adoptEpochLineage(
        scope,
        predecessor: seal.predecessor,
        sealId: seal.id,
        expectedBase: raw,
        receiveOnly: receiveOnly,
        nextBase: utf8.encode(
          RevisionReplicaLineage(
            receiveOnly ? null : next.heads.single,
            next.ids,
          ).encode(),
        ),
      );
      // No automatic rollback: the original lineage is preserved in the receipt.
      await EpochSuccessorFence(
        publisher: this,
        seal: seal,
      ).load(previouslySeen: next.ids);
      return review.status;
    } catch (_) {
      return EpochCarryStatus.blocked;
    } finally {
      _busy = false;
    }
  }

  /// Atomically preserve the old lineage and prepare the exact reviewed
  /// carry before dispatch. Ordinary replica recovery never replays it.
  Future<bool> adoptCarry(
    RevisionEpochSeal seal,
    JStudiosSchoolRepository repository, {
    required String ticket,
    required String expectedLocalFingerprint,
  }) async {
    if (_busy ||
        !_active ||
        repository.accountScope != 'school_${storage.scope}.sqlite') {
      return false;
    }
    _busy = true;
    try {
      final scope = storage.scope;
      final raw = await storage.readBase(scope);
      if (raw == null ||
          await storage.migrationFrozen(scope) ||
          await storage.readPendingWrite(scope) != null) {
        return false;
      }
      final lineage = RevisionReplicaLineage.decode(raw);
      final previous = await predecessor.load(previouslySeen: lineage.seen);
      final fence = EpochSuccessorFence(publisher: this, seal: seal);
      final next = await fence.load();
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final review = EpochCarryReview.inspect(
        seal: seal,
        predecessor: previous,
        successor: next,
        oldBase: lineage.base ?? '',
        seen: lineage.seen,
        local: local,
        hasPending: false,
      );
      if (review.status != EpochCarryStatus.mergeCandidate ||
          review.ticket != ticket ||
          local.fingerprint != expectedLocalFingerprint) {
        return false;
      }
      final candidate = review.candidate!, head = next[next.heads.single]!;
      await repository.validateBackupTables(
        candidate.tables,
        expectedLocalFingerprint: local.fingerprint,
      );
      final revision =
          candidate.fingerprint == head.document.snapshot.fingerprint
          ? head
          : SyncRevision.create(
              JStudiosV080CloudDocument(
                tenantId: seal.tenant,
                userId: seal.user,
                snapshot: candidate,
                writer: 'skolary-epoch-carry-v1:$ticket',
                writtenAt: head.document.writtenAt,
              ),
              [head.id],
            );
      if (revision.id != head.id && !next.canAppend(revision)) return false;
      final fresh = await fence.load(previouslySeen: next.ids);
      if (fresh.ids.length != next.ids.length ||
          fresh.heads.length != 1 ||
          fresh.heads.single != head.id ||
          await storage.readBase(scope) != raw ||
          await storage.readPendingWrite(scope) != null ||
          JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                  .fingerprint !=
              local.fingerprint ||
          !_active) {
        return false;
      }
      final intent = RevisionReplicaService.epochCarryIntent(
        revision: revision,
        localFingerprint: local.fingerprint,
        seen: next.ids,
      );
      await storage.adoptEpochLineage(
        scope,
        predecessor: seal.predecessor,
        sealId: seal.id,
        expectedBase: raw,
        nextBase: utf8.encode(RevisionReplicaLineage(null, next.ids).encode()),
        carryIntent: intent,
      );
      if (revision.id != head.id) {
        try {
          final current = await fence.load(previouslySeen: next.ids);
          if (current.ids.length == next.ids.length &&
              current.heads.length == 1 &&
              current.heads.single == head.id &&
              JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                      .fingerprint ==
                  local.fingerprint &&
              _active) {
            await fence.create(revision);
          }
        } catch (_) {
          /* One attempt only. */
        }
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _busy = false;
    }
  }

  /// Reopen only an atomically adopted generation. The original lineage
  /// and exact successor entry state are verified before using current base.
  Future<EpochSuccessorFence?> reopenAdopted(RevisionEpochSeal seal) async {
    if (!_active || _busy) return null;
    try {
      final scope = storage.scope;
      final raw = await storage.readEpochAdoption(scope, seal.predecessor);
      if (raw == null) return null;
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic> ||
          value.length != 4 ||
          !const {
            'skolary-epoch-adoption-v1',
            'skolary-epoch-receive-adoption-v1',
            'skolary-epoch-carry-adoption-v1',
          }.contains(value['format']) ||
          value['seal'] != seal.id ||
          value['oldBase'] is! String ||
          value['newBase'] is! String ||
          jsonEncode(value) != raw) {
        return null;
      }
      final old = RevisionReplicaLineage.decode(value['oldBase'] as String);
      final entry = RevisionReplicaLineage.decode(value['newBase'] as String);
      final currentRaw = await storage.readBase(scope);
      final current = RevisionReplicaLineage.decode(currentRaw);
      final predecessorGraph = await predecessor.load(previouslySeen: old.seen);
      final receiveOnly =
          value['format'] == 'skolary-epoch-receive-adoption-v1';
      final carry = value['format'] == 'skolary-epoch-carry-adoption-v1';
      final oldValid = receiveOnly
          ? old.base == null &&
                old.seen.length == seal.checkpoint.sizes.length &&
                old.seen.contains(seal.predecessor) &&
                entry.base == null
          : old.base != null &&
                seal.checkpoint.sizes.containsKey(old.base) &&
                predecessorGraph[old.base!] != null &&
                (carry
                    ? entry.base == null &&
                          (current.base != null ||
                              await storage.readPendingWrite(scope) != null)
                    : entry.base != null && current.base != null);
      if (!oldValid ||
          currentRaw == null ||
          !seal.checkpoint.sizes.keys.toSet().containsAll(old.seen) ||
          !entry.seen.contains(seal.successorRoot) ||
          !current.seen.containsAll(entry.seen)) {
        return null;
      }
      final fence = EpochSuccessorFence(publisher: this, seal: seal);
      final graph = await fence.load(previouslySeen: current.seen);
      if ((current.base != null && graph[current.base!] == null) ||
          (entry.base != null && graph[entry.base!] == null) ||
          await storage.readBase(scope) != currentRaw ||
          !_active) {
        return null;
      }
      return fence;
    } catch (_) {
      return null;
    }
  }

  Future<EpochPublicationStatus> publish(RevisionEpochSeal approved) async {
    if (_busy) return EpochPublicationStatus.busy;
    if (!_active) return EpochPublicationStatus.reviewRequired;
    _busy = true;
    try {
      final existing = await cloud.readEpochSeal(approved.predecessor);
      if (existing != null && existing.encode() != approved.encode()) {
        return EpochPublicationStatus.competingSeal;
      }
      final first = await inspectPredecessor(approved);
      if (first.status == EpochPredecessorStatus.lateChanges) {
        if (existing != null) {
          await storage.recordEpochFence(
            storage.scope,
            approved.predecessor,
            'blocked',
            approved.id,
          );
        }
        return EpochPublicationStatus.lateChanges;
      }
      if (first.status != EpochPredecessorStatus.exact ||
          await storage.readEpochFence(
                storage.scope,
                approved.predecessor,
                'blocked',
              ) !=
              null) {
        return EpochPublicationStatus.blocked;
      }
      final root = await verifiedRoot(approved);
      final scope = storage.scope;
      final raw = await storage.readBase(scope);
      final lineage = RevisionReplicaLineage.decode(raw);
      if (raw == null ||
          lineage.base != approved.checkpoint.head ||
          !lineage.seen.containsAll(approved.checkpoint.sizes.keys) ||
          await storage.readPendingWrite(scope) != null ||
          await storage.migrationFrozen(scope)) {
        return EpochPublicationStatus.stale;
      }
      Future<bool> current() async {
        _requireActive();
        final review = await inspect();
        return review.status == RevisionCheckpointStatus.ready &&
            review.checkpoint?.encode() == approved.checkpoint.encode() &&
            await storage.readBase(scope) == raw &&
            await storage.readPendingWrite(scope) == null &&
            !await storage.migrationFrozen(scope) &&
            _active;
      }

      if (!await current()) return EpochPublicationStatus.stale;
      var seal = existing;
      if (seal == null) {
        if (!await storage.claimEpochAttempt(
          scope,
          'seal',
          approved.predecessor,
          approved.id,
          expectedBase: raw,
        )) {
          return EpochPublicationStatus.sealUnconfirmed;
        }
        if (!await current()) return EpochPublicationStatus.stale;
        try {
          await cloud.createEpochSeal(approved);
        } catch (_) {}
        _requireActive();
        seal = await cloud.readEpochSeal(approved.predecessor);
      }
      if (seal == null) return EpochPublicationStatus.sealUnconfirmed;
      if (seal.encode() != approved.encode()) {
        return EpochPublicationStatus.competingSeal;
      }
      await storage.recordEpochFence(
        scope,
        approved.predecessor,
        'observed',
        approved.id,
      );
      final afterSeal = await inspectPredecessor(approved);
      if (afterSeal.status == EpochPredecessorStatus.lateChanges) {
        await storage.recordEpochFence(
          scope,
          approved.predecessor,
          'blocked',
          approved.id,
        );
        return EpochPublicationStatus.lateChanges;
      }
      if (afterSeal.status != EpochPredecessorStatus.exact) {
        return EpochPublicationStatus.blocked;
      }
      if (!await current()) return EpochPublicationStatus.stale;

      var graph = await cloud.loadSuccessor(approved);
      if (graph.ids.isEmpty) {
        if (!await storage.claimEpochAttempt(
          scope,
          'root',
          approved.predecessor,
          approved.id,
          expectedBase: raw,
        )) {
          return EpochPublicationStatus.rootUnconfirmed;
        }
        if (!await current()) return EpochPublicationStatus.stale;
        try {
          await cloud.createSuccessor(approved, root);
        } catch (_) {}
        _requireActive();
        graph = await cloud.loadSuccessor(approved);
      }
      if (graph[root.id]?.raw != root.raw) {
        return EpochPublicationStatus.rootUnconfirmed;
      }
      if ((await cloud.readEpochSeal(approved.predecessor))?.encode() !=
          approved.encode()) {
        return EpochPublicationStatus.blocked;
      }
      final finalReview = await inspectPredecessor(approved);
      if (finalReview.status == EpochPredecessorStatus.lateChanges) {
        await storage.recordEpochFence(
          scope,
          approved.predecessor,
          'blocked',
          approved.id,
        );
        return EpochPublicationStatus.lateChanges;
      }
      if (finalReview.status != EpochPredecessorStatus.exact) {
        return EpochPublicationStatus.blocked;
      }
      if ((await verifiedRoot(approved)).raw != root.raw || !await current()) {
        return EpochPublicationStatus.stale;
      }
      return EpochPublicationStatus.complete;
    } catch (_) {
      return EpochPublicationStatus.blocked;
    } finally {
      _busy = false;
    }
  }
}

/// Fences both sides of a transition. A request dispatched before the seal can
/// still commit, so successor access rechecks the full predecessor graph.
/// These wrappers are not a distributed lock and are not registered in the app.
class EpochPredecessorFence implements RevisionTransport {
  EpochPredecessorFence(
    this.inner,
    this.cloud,
    this.root, {
    required this.storage,
  }) {
    if (!storage.isRevisionStore ||
        JStudiosSchoolRepository.scopedFileName(inner.tenantId, inner.user) !=
            'school_${storage.scope}.sqlite') {
      throw ArgumentError('Foreign epoch fence storage.');
    }
  }
  final SqliteSyncStorage storage;
  final RevisionTransport inner;
  final RevisionEpochCloud cloud;
  final String root;
  bool _sealed = false;
  @override
  String get tenantId => inner.tenantId;
  @override
  String get user => inner.user;
  @override
  bool Function() get active =>
      () => !_sealed && inner.active();
  @override
  bool get allowsSyntheticBootstrap => false;
  Future<void> _check() async {
    if (!active()) throw StateError('Predecessor fenced.');
    if (await storage.readEpochFence(storage.scope, root, 'observed') != null ||
        await storage.readEpochAdoption(storage.scope, root) != null ||
        await storage.hasEpochSealAttempt(storage.scope, root)) {
      _sealed = true;
      throw StateError('Predecessor previously sealed.');
    }
    final seal = await cloud.readEpochSeal(root);
    if (seal != null) {
      _sealed = true;
      await storage.recordEpochFence(storage.scope, root, 'observed', seal.id);
      throw StateError('Predecessor sealed.');
    }
    if (!active()) throw StateError('Predecessor fenced.');
  }

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    await _check();
    final graph = await inner.load(previouslySeen: previouslySeen);
    if (graph[root]?.parents.isEmpty != true) {
      throw StateError('Foreign predecessor.');
    }
    await _check();
    return graph;
  }

  @override
  Future<void> create(SyncRevision revision) async {
    final graph = await load();
    if (revision.parents.isEmpty ||
        !graph.ids.containsAll(revision.parents) ||
        !graph.canAppend(revision)) {
      throw StateError('Invalid predecessor write.');
    }
    await _check();
    await inner.create(revision);
    await _check();
  }
}

class EpochSuccessorFence implements RevisionTransport {
  EpochSuccessorFence({required this.publisher, required this.seal});
  final RevisionEpochPublisher publisher;
  final RevisionEpochSeal seal;
  bool _blocked = false;
  @override
  String get tenantId => seal.tenant;
  @override
  String get user => seal.user;
  @override
  bool Function() get active =>
      () => !_blocked && publisher._active;
  @override
  bool get allowsSyntheticBootstrap => false;
  Future<SyncRevision> _check() async {
    if (!active()) throw StateError('Successor fenced.');
    final store = publisher.storage;
    if (await store.migrationFrozen(store.scope) ||
        await store.readEpochFence(store.scope, seal.predecessor, 'blocked') !=
            null) {
      _blocked = true;
      throw StateError('Successor previously blocked.');
    }
    if ((await publisher.cloud.readEpochSeal(seal.predecessor))?.encode() !=
            seal.encode() ||
        (await publisher.inspectPredecessor(seal)).status !=
            EpochPredecessorStatus.exact) {
      _blocked = true;
      await store.recordEpochFence(
        store.scope,
        seal.predecessor,
        'blocked',
        seal.id,
      );
      throw StateError('Predecessor changed or seal disappeared.');
    }
    await store.recordEpochFence(
      store.scope,
      seal.predecessor,
      'observed',
      seal.id,
    );
    final root = await publisher.verifiedRoot(seal);
    // Even the first-generation client must stop when its own generation
    // is sealed. A confirmed observation survives restart and disappearance
    // of the later seal. Historical verification is a separate read-only path.
    final ownRoot = seal.successorRoot;
    if (await store.readEpochFence(store.scope, ownRoot, 'observed') != null ||
        await store.readEpochFence(store.scope, ownRoot, 'blocked') != null ||
        await store.readEpochAdoption(store.scope, ownRoot) != null ||
        await store.hasEpochSealAttempt(store.scope, ownRoot)) {
      _blocked = true;
      throw StateError('Successor generation previously sealed.');
    }
    final later = await publisher.cloud.readEpochSeal(ownRoot);
    if (later != null) {
      _blocked = true;
      await store.recordEpochFence(store.scope, ownRoot, 'observed', later.id);
      throw StateError('Successor generation sealed.');
    }
    if (!active()) throw StateError('Successor fenced.');
    return root;
  }

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    final root = await _check();
    final graph = await publisher.cloud.loadSuccessor(
      seal,
      previouslySeen: previouslySeen,
    );
    if (graph[root.id]?.raw != root.raw) {
      throw StateError('Successor not initialized.');
    }
    await _check();
    return graph;
  }

  @override
  Future<void> create(SyncRevision revision) async {
    final graph = await load();
    if (revision.parents.isEmpty ||
        !graph.ids.containsAll(revision.parents) ||
        !graph.canAppend(revision)) {
      throw StateError('Invalid successor write.');
    }
    await _check();
    await publisher.cloud.createSuccessor(seal, revision);
    await _check();
  }
}
