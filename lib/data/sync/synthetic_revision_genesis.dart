import 'dart:convert';
import 'dart:typed_data';

import '../../domain/sync/revision_genesis_anchor.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/sync_revision.dart';
import '../backup/school_backup_service.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_transport.dart';
import 'revision_genesis_transport.dart';
import 'revision_startup_policy.dart';

enum GenesisStatus {
  complete,
  reviewRequired,
  manifestUnconfirmed,
  rootUnconfirmed,
  competing,
  localChanged,
  blocked,
  busy,
}

enum _Phase {
  manifestAttempted,
  manifestVerified,
  rootAttempted,
  complete,
  blocked,
}

final class _Journal {
  const _Journal(this.anchor, this.phase);
  final RevisionGenesisAnchor anchor;
  final _Phase phase;
  String encode() => jsonEncode({
    'format': 'skolary-genesis-journal-v1',
    'anchor': anchor.encode(),
    'phase': phase.name,
  });
  static _Journal decode(String raw, SyntheticGenesisCloud cloud) {
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 3 ||
        v['format'] != 'skolary-genesis-journal-v1' ||
        v['anchor'] is! String ||
        v['phase'] is! String) {
      throw const FormatException('Invalid genesis journal.');
    }
    final result = _Journal(
      RevisionGenesisAnchor.decode(
        v['anchor'] as String,
        tenant: cloud.tenantId,
        user: cloud.user,
      ),
      _Phase.values.byName(v['phase'] as String),
    );
    if (result.encode() != raw) {
      throw const FormatException('Noncanonical genesis journal.');
    }
    return result;
  }
}

final class GenesisReview {
  const GenesisReview._(this._publisher, this.anchor);
  final SyntheticRevisionGenesis _publisher;
  final RevisionGenesisAnchor anchor;
}

enum GenesisJoinStatus { current, root, empty, diverged, conflict, unavailable }

final class GenesisJoinReview {
  const GenesisJoinReview._(
    this._owner,
    this.status,
    this.anchor,
    this.head,
    this.base,
    this.localFingerprint,
    this.seen,
  );
  final SyntheticRevisionGenesis _owner;
  final GenesisJoinStatus status;
  final RevisionGenesisAnchor? anchor;
  final String? head, base, localFingerprint;
  final Set<String> seen;
  bool get ready =>
      status == GenesisJoinStatus.current ||
      status == GenesisJoinStatus.root ||
      status == GenesisJoinStatus.empty;
  String? get ticket => ready
      ? SyncRevision.digest(
          jsonEncode([
            status.name,
            anchor!.encode(),
            head,
            base,
            localFingerprint,
            seen.toList()..sort(),
          ]),
        )
      : null;
}

/// No real-account registration or automatic startup. Empty as well as
/// nonempty first snapshots require an explicit review and verified backup.
/// A crash/lost response never authorizes repeating a dispatched create.
final class SyntheticRevisionGenesis {
  SyntheticRevisionGenesis({
    required this.cloud,
    required this.repository,
    required this.storage,
    required this.authorized,
    required this.legacyQuiescent,
    required this.pendingLegacyWrite,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (!cloud.tenantId.startsWith('synthetic-') ||
        !cloud.user.startsWith('synthetic-') ||
        !cloud.allowsSyntheticBootstrap) {
      throw ArgumentError('Synthetic genesis workspace required.');
    }
    _requireScope();
  }

  /// Real account *preview* remains separately compile- and scope-gated.
  /// The app must also hold the active account and drained legacy leases.
  SyntheticRevisionGenesis.accountPreview({
    required this.cloud,
    required this.repository,
    required this.storage,
    required this.authorized,
    required this.legacyQuiescent,
    required this.pendingLegacyWrite,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (!accountPreviewEnabled ||
        cloud.allowsSyntheticBootstrap ||
        repository.accountScope != RevisionStartupPolicy.approvedScope ||
        !_active) {
      throw UnsupportedError('Account genesis preview disabled.');
    }
    _requireScope();
  }

  static const accountPreviewEnabled =
      bool.fromEnvironment('SKOLARY_REVISION_GENESIS_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_STORAGE_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_WRITE_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_ACCOUNT_PREVIEW') &&
      !bool.fromEnvironment('SKOLARY_REVISION_PREFLIGHT_ONLY');

  void _requireScope() {
    if (!storage.isRevisionStore ||
        repository.accountScope !=
            JStudiosSchoolRepository.scopedFileName(
              cloud.tenantId,
              cloud.user,
            ) ||
        repository.accountScope != 'school_${storage.scope}.sqlite') {
      throw ArgumentError('Foreign genesis workspace.');
    }
  }

  final SyntheticGenesisCloud cloud;
  final JStudiosSchoolRepository repository;
  final SqliteSyncStorage storage;
  final bool Function() authorized, legacyQuiescent;
  final Future<bool> Function() pendingLegacyWrite;
  final DateTime Function() _clock;
  bool _busy = false;
  String get _scope => storage.scope;
  bool get _active => cloud.active() && authorized() && legacyQuiescent();
  Future<bool> _eligible() async =>
      _active &&
      !await pendingLegacyWrite() &&
      !await storage.migrationFrozen(_scope) &&
      await storage.readInitialLegacyAttempt(_scope) == null &&
      await storage.readBase(_scope) == null &&
      await storage.readPendingWrite(_scope) == null &&
      _active;
  Future<JStudiosV080Snapshot> _snapshot() async =>
      JStudiosV080Snapshot(tables: await repository.exportSyncTables());

  Future<GenesisReview?> inspect() async {
    if (_busy) return null;
    _busy = true;
    try {
      if (!await _eligible() ||
          await storage.readMigrationJournal(_scope) != null) {
        return null;
      }
      final first = await cloud.inventory();
      if (!first.vacant) return null;
      final snapshot = await _snapshot();
      await repository.validateBackupTables(
        snapshot.tables,
        expectedLocalFingerprint: snapshot.fingerprint,
      );
      final a = RevisionGenesisAnchor.prepare(
        tenant: cloud.tenantId,
        user: cloud.user,
        drive: first.drive,
        root: first.root,
        snapshot: snapshot,
        createdAt: _clock(),
      ).anchor;
      final fresh = await cloud.inventory();
      if (!fresh.matches(a) ||
          !fresh.vacant ||
          !await _eligible() ||
          await storage.readMigrationJournal(_scope) != null ||
          (await _snapshot()).fingerprint != a.fingerprint ||
          !_active) {
        return null;
      }
      return GenesisReview._(this, a);
    } catch (_) {
      return null;
    } finally {
      _busy = false;
    }
  }

  Future<bool> _backupMatches(
    RevisionGenesisAnchor a,
    Uint8List bytes,
    String password,
  ) async {
    final plan = await SchoolBackupService(repository).prepare(bytes, password);
    return plan.unchanged &&
        (await _snapshot()).fingerprint == a.fingerprint &&
        _active;
  }

  Future<GenesisStatus> publish(
    GenesisReview review, {
    required Uint8List backup,
    required String password,
  }) async {
    if (_busy) return GenesisStatus.busy;
    if (!identical(review._publisher, this)) {
      return GenesisStatus.reviewRequired;
    }
    _busy = true;
    bool claimed = false;
    try {
      final a = review.anchor;
      if (!await _eligible() ||
          await storage.readMigrationJournal(_scope) != null ||
          !await _backupMatches(a, backup, password)) {
        return GenesisStatus.reviewRequired;
      }
      final state = await cloud.inventory();
      if (!state.vacant ||
          !state.matches(a) ||
          !await _eligible() ||
          (await _snapshot()).fingerprint != a.fingerprint) {
        return GenesisStatus.reviewRequired;
      }
      final j = _Journal(a, _Phase.manifestAttempted);
      await storage.claimGenesisJournal(_scope, utf8.encode(j.encode()));
      claimed = true;
      final fresh = await cloud.inventory();
      if (!fresh.vacant || !fresh.matches(a)) {
        await _block(j);
        return GenesisStatus.competing;
      }
      if (!await _eligible() ||
          (await _snapshot()).fingerprint != a.fingerprint ||
          !_active) {
        return GenesisStatus.localChanged;
      }
      try {
        await cloud.createGenesisManifest(a);
      } catch (_) {
        // Reconcile exactly once; a timeout is not permission to replay.
      }
      return await _continue(j);
    } catch (_) {
      if (!claimed) return GenesisStatus.reviewRequired;
      try {
        final raw = await storage.readMigrationJournal(_scope);
        if (raw != null) {
          final phase = _Journal.decode(raw, cloud).phase;
          if (phase == _Phase.rootAttempted) {
            return GenesisStatus.rootUnconfirmed;
          }
          if (phase == _Phase.blocked || phase == _Phase.complete) {
            return GenesisStatus.blocked;
          }
        }
      } catch (_) {
        return GenesisStatus.blocked;
      }
      return GenesisStatus.manifestUnconfirmed;
    } finally {
      _busy = false;
    }
  }

  /// Explicitly resume from an existing receipt; a fresh matching backup is
  /// required again. A previously attempted manifest/root is never resent.
  Future<GenesisStatus> resume({
    required Uint8List backup,
    required String password,
  }) async {
    if (_busy) return GenesisStatus.busy;
    _busy = true;
    try {
      if (!await _eligible()) return GenesisStatus.blocked;
      final raw = await storage.readMigrationJournal(_scope);
      if (raw == null) return GenesisStatus.reviewRequired;
      final j = _Journal.decode(raw, cloud);
      if (j.phase == _Phase.blocked || j.phase == _Phase.complete) {
        return GenesisStatus.blocked;
      }
      if (!await _backupMatches(j.anchor, backup, password)) {
        return GenesisStatus.reviewRequired;
      }
      return await _continue(j);
    } catch (_) {
      return GenesisStatus.blocked;
    } finally {
      _busy = false;
    }
  }

  Future<_Journal> _advance(_Journal j, _Phase phase) async {
    final next = _Journal(j.anchor, phase);
    if (!await _eligible()) throw StateError('Genesis authorization ended.');
    await storage.advanceMigrationJournal(
      _scope,
      expected: j.encode(),
      bytes: utf8.encode(next.encode()),
    );
    return next;
  }

  Future<void> _block(_Journal j) async {
    if (_active) await _advance(j, _Phase.blocked);
  }

  Future<GenesisStatus> _continue(_Journal initial) async {
    var j = initial;
    final a = j.anchor;
    if (!await _eligible()) return GenesisStatus.blocked;
    var state = await cloud.inventory();
    if (!state.matches(a) ||
        state.manifest != null && state.manifest != a.encode() ||
        state.manifest == null &&
            (j.phase != _Phase.manifestAttempted ||
                state.graph.ids.isNotEmpty)) {
      await _block(j);
      return GenesisStatus.competing;
    }
    if (state.manifest == null) return GenesisStatus.manifestUnconfirmed;
    if ((await _snapshot()).fingerprint != a.fingerprint) {
      return GenesisStatus.localChanged;
    }
    if (j.phase == _Phase.manifestAttempted) {
      j = await _advance(j, _Phase.manifestVerified);
    }
    if (state.graph.ids.isEmpty) {
      if (j.phase == _Phase.rootAttempted) return GenesisStatus.rootUnconfirmed;
      final root = a.reconstruct(await _snapshot());
      j = await _advance(j, _Phase.rootAttempted);
      final fresh = await cloud.inventory();
      if (!fresh.matches(a) ||
          fresh.manifest != a.encode() ||
          fresh.graph.ids.isNotEmpty) {
        await _block(j);
        return GenesisStatus.competing;
      }
      if (!await _eligible() ||
          (await _snapshot()).fingerprint != a.fingerprint ||
          !_active) {
        return GenesisStatus.localChanged;
      }
      try {
        await cloud.create(root);
      } catch (_) {}
      if (!await _eligible()) return GenesisStatus.blocked;
      state = await cloud.inventory();
    }
    if (!state.matches(a) || state.manifest != a.encode()) {
      await _block(j);
      return GenesisStatus.competing;
    }
    if (state.graph.ids.isEmpty) return GenesisStatus.rootUnconfirmed;
    if (j.phase != _Phase.rootAttempted ||
        state.graph.ids.length != 1 ||
        !a.containsRoot(state.graph)) {
      await _block(j);
      return GenesisStatus.competing;
    }
    final snapshot = await _snapshot();
    if (snapshot.fingerprint != a.fingerprint) {
      return GenesisStatus.localChanged;
    }
    final last = await cloud.inventory(previouslySeen: {a.rootId});
    if (!last.matches(a) ||
        last.manifest != a.encode() ||
        last.graph.ids.length != 1 ||
        !a.containsRoot(last.graph)) {
      await _block(j);
      return GenesisStatus.competing;
    }
    if (!await _eligible() ||
        (await _snapshot()).fingerprint != a.fingerprint ||
        !_active) {
      return GenesisStatus.localChanged;
    }
    await storage.completeMigrationJournal(
      _scope,
      expected: j.encode(),
      journalBytes: utf8.encode(_Journal(a, _Phase.complete).encode()),
      baseBytes: utf8.encode(
        RevisionReplicaLineage(a.rootId, [a.rootId]).encode(),
      ),
    );
    return _active ? GenesisStatus.complete : GenesisStatus.blocked;
  }

  GenesisJoinReview _unavailable(GenesisJoinStatus status) =>
      GenesisJoinReview._(this, status, null, null, null, null, const {});

  Future<GenesisJoinReview> inspectJoin() async {
    if (_busy) return _unavailable(GenesisJoinStatus.unavailable);
    _busy = true;
    try {
      return await _inspectJoin();
    } catch (_) {
      return _unavailable(GenesisJoinStatus.unavailable);
    } finally {
      _busy = false;
    }
  }

  Future<GenesisJoinReview> _inspectJoin() async {
    final blocked = _unavailable(GenesisJoinStatus.unavailable);
    if (!await _eligible() ||
        await storage.readMigrationJournal(_scope) != null) {
      return blocked;
    }
    final first = await cloud.inventory();
    if (!first.clean || first.manifest == null) return blocked;
    final a = RevisionGenesisAnchor.decode(
      first.manifest!,
      tenant: cloud.tenantId,
      user: cloud.user,
    );
    if (!first.matches(a) || !a.containsRoot(first.graph)) return blocked;
    if (first.graph.heads.length != 1) {
      return _unavailable(GenesisJoinStatus.conflict);
    }
    final head = first.graph[first.graph.heads.single]!;
    final local = await _snapshot();
    final GenesisJoinStatus status;
    final String? base;
    if (local.fingerprint == head.document.snapshot.fingerprint) {
      status = GenesisJoinStatus.current;
      base = head.id;
    } else if (local.fingerprint == a.fingerprint) {
      status = GenesisJoinStatus.root;
      base = a.rootId;
    } else if (local.isEmpty) {
      status = GenesisJoinStatus.empty;
      base = null;
    } else {
      return _unavailable(GenesisJoinStatus.diverged);
    }
    await repository.validateBackupTables(
      head.document.snapshot.tables,
      expectedLocalFingerprint: local.fingerprint,
    );
    final fresh = await cloud.inventory(previouslySeen: first.graph.ids);
    if (!fresh.matches(a) ||
        fresh.manifest != a.encode() ||
        !a.containsRoot(fresh.graph) ||
        fresh.graph.ids.length != first.graph.ids.length ||
        fresh.graph.heads.length != 1 ||
        fresh.graph.heads.single != head.id ||
        !fresh.graph.ids.containsAll(first.graph.ids) ||
        !await _eligible() ||
        await storage.readMigrationJournal(_scope) != null ||
        (await _snapshot()).fingerprint != local.fingerprint ||
        !_active) {
      return blocked;
    }
    return GenesisJoinReview._(
      this,
      status,
      a,
      head.id,
      base,
      local.fingerprint,
      Set.unmodifiable(first.graph.ids),
    );
  }

  /// Explicit adoption only. No local import, no cloud write and no
  /// overwriting divergent local records. The replica engine later receives
  /// the head through its ordinary journaled and authorized import path.
  Future<GenesisStatus> adopt(
    GenesisJoinReview review, {
    required Uint8List backup,
    required String password,
  }) async {
    if (_busy) return GenesisStatus.busy;
    if (!identical(review._owner, this) || !review.ready) {
      return GenesisStatus.reviewRequired;
    }
    _busy = true;
    try {
      final plan = await SchoolBackupService(repository)
          .prepare(backup, password);
      if (!plan.unchanged) return GenesisStatus.reviewRequired;
      final fresh = await _inspectJoin();
      if (!fresh.ready || fresh.ticket != review.ticket || !_active) {
        return GenesisStatus.reviewRequired;
      }
      final j = _Journal(fresh.anchor!, _Phase.complete);
      // No remote write occurs, so the join needs no pre-write receipt.
      // The final transaction checks both the cutover and competing claims.
      if (!await _eligible() ||
          (await _snapshot()).fingerprint != fresh.localFingerprint ||
          !_active) {
        return GenesisStatus.blocked;
      }
      final last = await cloud.inventory(previouslySeen: fresh.seen);
      if (!last.matches(fresh.anchor!) ||
          last.manifest != fresh.anchor!.encode() ||
          !fresh.anchor!.containsRoot(last.graph) ||
          last.graph.ids.length != fresh.seen.length ||
          last.graph.heads.length != 1 ||
          last.graph.heads.single != fresh.head ||
          !await _eligible() ||
          (await _snapshot()).fingerprint != fresh.localFingerprint ||
          !_active) {
        return GenesisStatus.blocked;
      }
      await storage.completeMigrationJournal(
        _scope,
        expected: null,
        requireFreshGenesis: true,
        journalBytes: utf8.encode(j.encode()),
        baseBytes: utf8.encode(
          RevisionReplicaLineage(fresh.base, fresh.seen).encode(),
        ),
      );
      return _active ? GenesisStatus.complete : GenesisStatus.blocked;
    } catch (_) {
      return GenesisStatus.blocked;
    } finally {
      _busy = false;
    }
  }

  /// Read-only completed manifest for the shared archive coordinator.
  Future<RevisionGenesisAnchor?> completedAnchor() async {
    if (_busy || !_active) return null;
    try {
      final raw = await storage.readMigrationJournal(_scope);
      if (raw == null ||
          await storage.migrationFrozen(_scope) ||
          await pendingLegacyWrite()) {
        return null;
      }
      final j = _Journal.decode(raw, cloud);
      final lineage = RevisionReplicaLineage.decode(
        await storage.readBase(_scope),
      );
      return j.phase == _Phase.complete &&
              lineage.seen.contains(j.anchor.rootId) &&
              _active
          ? j.anchor
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Only the account epoch owner may use the unfenced predecessor for
  /// verifying the sealed history after local lineage adoption. This is
  /// not a replica or permission to write old revisions.
  Future<({RevisionGenesisAnchor anchor, RevisionTransport transport})?>
  epochPredecessor() async {
    if (_busy ||
        !_active ||
        !accountPreviewEnabled ||
        cloud.allowsSyntheticBootstrap) {
      return null;
    }
    try {
      if (await storage.migrationFrozen(_scope) || await pendingLegacyWrite()) {
        return null;
      }
      final raw = await storage.readMigrationJournal(_scope);
      if (raw == null) return null;
      final j = _Journal.decode(raw, cloud);
      if (j.phase != _Phase.complete) return null;
      final fence = _GenesisFence(this, j.anchor);
      await fence.load();
      return _active ? (anchor: j.anchor, transport: fence) : null;
    } catch (_) {
      return null;
    }
  }

  /// Only completed, locally anchored synthetic sessions can attach.
  /// No generic root initialization, implicit import or production fallback.
  Future<RevisionTransport?> attach() async {
    if (_busy || !_active) return null;
    _busy = true;
    try {
      if (await storage.migrationFrozen(_scope) || await pendingLegacyWrite()) {
        return null;
      }
      final raw = await storage.readMigrationJournal(_scope);
      if (raw == null) return null;
      final j = _Journal.decode(raw, cloud);
      final lineage = RevisionReplicaLineage.decode(
        await storage.readBase(_scope),
      );
      if (j.phase != _Phase.complete ||
          !lineage.seen.contains(j.anchor.rootId)) {
        return null;
      }
      final fence = _GenesisFence(this, j.anchor);
      await fence.load(previouslySeen: lineage.seen);
      return _active ? fence : null;
    } catch (_) {
      return null;
    } finally {
      _busy = false;
    }
  }
}

/// Permanent local freeze on confirmed drift. An authenticated write path
/// can publish the shared freeze witness once; reads never mutate the cloud.
final class _GenesisFence implements RevisionTransport {
  _GenesisFence(this.owner, this.anchor);
  final SyntheticRevisionGenesis owner;
  final RevisionGenesisAnchor anchor;
  bool _frozen = false;
  SyntheticGenesisCloud get cloud => owner.cloud;
  @override
  String get tenantId => anchor.tenant;
  @override
  String get user => anchor.user;
  @override
  bool get allowsSyntheticBootstrap => false;
  @override
  bool Function() get active =>
      () => !_frozen && owner._active;

  Future<Never> _freeze({required bool mutating}) async {
    _frozen = true;
    if (owner._active) {
      await owner.storage.recordMigrationFreeze(owner._scope);
      if (mutating &&
          owner._active &&
          await owner.storage.claimFreezeWitnessAttempt(owner._scope)) {
        try {
          await cloud.createGenesisFreeze(anchor);
        } catch (_) {}
      }
    }
    throw StateError('Genesis frozen.');
  }

  Future<SyncRevisionGraph> _check(
    Set<String> seen, {
    required bool mutating,
  }) async {
    if (!active() ||
        await owner.pendingLegacyWrite() ||
        await owner.storage.migrationFrozen(owner._scope)) {
      throw StateError('Genesis unavailable.');
    }
    final state = await cloud.inventory(previouslySeen: seen);
    if (!active()) throw StateError('Genesis session ended.');
    if (!state.matches(anchor) ||
        state.manifest != anchor.encode() ||
        !anchor.containsRoot(state.graph)) {
      return _freeze(mutating: mutating);
    }
    if (!state.graph.ids.containsAll(seen)) {
      throw StateError('Incomplete genesis history.');
    }
    return state.graph;
  }

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    final graph = await _check(previouslySeen, mutating: false);
    return _check(graph.ids, mutating: false);
  }

  @override
  Future<void> create(SyncRevision revision) async {
    final graph = await _check({}, mutating: true);
    if (revision.document.tenantId != tenantId ||
        revision.document.userId != user ||
        revision.parents.isEmpty ||
        !graph.ids.containsAll(revision.parents) ||
        !graph.canAppend(revision)) {
      throw StateError('Invalid genesis revision.');
    }
    await _check(graph.ids, mutating: true);
    await cloud.create(revision);
    await _check({...graph.ids, revision.id}, mutating: true);
  }
}
