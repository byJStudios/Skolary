import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/updates/update_pause_lease.dart';
import 'sync_drain_gate.dart';

import '../../core/microsoft_user.dart';
import '../backup/school_backup_service.dart';
import '../../domain/sync/revision_conflict_review.dart';
import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_legacy_drift_review.dart';
import '../../domain/sync/revision_migration_anchor.dart';
import 'revision_migration_publisher.dart';
import 'revision_archive_publisher.dart';
import 'revision_epoch_publisher.dart';
import '../../domain/sync/revision_epoch_seal.dart';
import 'revision_probe_transport.dart';
import 'revision_replica_service.dart';
import 'revision_sync_coordinator.dart';
import 'synthetic_revision_genesis.dart';

/// One account-scoped UI owner. No implicit migration, network on mount,
/// credential acquisition, legacy fallback or sync until explicitly enabled.
/// The authenticated gate owns and revokes the underlying session/resources.
class RevisionSyncSessionController extends ChangeNotifier {
  RevisionSyncSessionController({
    required this.session,
    required this.writer,
    this.authorizePreflight,
  }) {
    if (!session.active) throw StateError('Inactive revision session.');
  }

  final RevisionAccountSyncPreview session;
  final String writer;
  final Future<void> Function()? authorizePreflight;
  bool get canAuthorizePreflight => authorizePreflight != null;
  bool get canPublishInitialMigration =>
      session.allowInitialPublication && !preflightOnly;
  Future<void> authorizeAndInspect() => _perform(() async {
    if (!canAuthorizePreflight || attached) return;
    _verifiedBackupAnchor = null;
    _verifiedJoinTicket = null;
    joinReview = null;
    migrationReview = null;
    _clearGenesis();
    await authorizePreflight!();
    if (!active) return;
    final value = await session.inspect();
    if (active) migrationReview = value;
  });
  GenesisReview? genesisReview;
  GenesisJoinReview? genesisJoinReview;
  GenesisStatus? genesisResult;
  bool genesisInspected = false;
  bool get genesisAvailable => session.genesisAvailable;
  bool get genesisAttached => session.genesisAttached;
  bool get canInitializeGenesis =>
      genesisAvailable && session.allowInitialPublication;
  void _clearGenesis() {
    genesisReview = null;
    genesisJoinReview = null;
    genesisResult = null;
    genesisInspected = false;
  }

  void _clearLegacyReviews() {
    _verifiedBackupAnchor = null;
    _verifiedJoinTicket = null;
    migrationReview = null;
    joinReview = null;
    publication = null;
  }

  Future<void> inspectGenesis({required bool join}) => _perform(() async {
    if (attached || !genesisAvailable || (!join && !canInitializeGenesis)) {
      return;
    }
    _clearGenesis();
    _clearLegacyReviews();
    if (join) {
      final review = await session.inspectGenesisJoin();
      if (active) genesisJoinReview = review;
    } else {
      final review = await session.inspectGenesis();
      if (active) genesisReview = review;
    }
    if (active) genesisInspected = true;
  });

  /// Password and bytes live only for this explicitly confirmed operation.
  /// The service verifies the file against the exact reviewed local state.
  Future<void> confirmGenesis(
    Uint8List backup,
    String password, {
    GenesisReview? initial,
    GenesisJoinReview? join,
    bool resume = false,
  }) => _perform(() async {
    if (attached ||
        !genesisAvailable ||
        (initial != null ? 1 : 0) + (join != null ? 1 : 0) + (resume ? 1 : 0) !=
            1 ||
        (initial != null &&
            (!canInitializeGenesis || !identical(initial, genesisReview))) ||
        (join != null &&
            (!join.ready || !identical(join, genesisJoinReview))) ||
        (resume && !canInitializeGenesis)) {
      return;
    }
    _clearGenesis();
    _clearLegacyReviews();
    final result = initial != null
        ? await session.publishGenesis(initial, backup, password)
        : join != null
        ? await session.adoptGenesis(join, backup, password)
        : await session.resumeGenesis(backup, password);
    if (!active) return;
    genesisResult = result;
    if (result == GenesisStatus.complete) await _attach();
  });
  RevisionAccountReplica? _replica;
  RevisionSyncCoordinator? _center;
  bool _closed = false, _disposed = false, _busy = false;
  final _manualUpdateDrain = SyncDrainGate();
  bool Function()? _importGate;
  ValueChanged<bool>? _analyticsResult;
  void setAnalyticsResult(ValueChanged<bool>? callback) {
    _analyticsResult = active ? callback : null;
  }

  void _reportAnalytics(bool ok) {
    if (active) {
      try {
        _analyticsResult?.call(ok);
      } catch (_) {}
    }
  }

  RevisionMigrationReview? migrationReview;
  String? _verifiedBackupAnchor;
  RevisionJoinReview? joinReview;
  String? _verifiedJoinTicket;
  bool get joinBackupVerified =>
      joinReview?.ticket != null && joinReview!.ticket == _verifiedJoinTicket;
  bool get canConfirmJoin =>
      active &&
      !busy &&
      !attached &&
      !preflightOnly &&
      joinReview?.ready == true &&
      (!joinReview!.requiresBackup || joinBackupVerified);
  bool get migrationBackupVerified =>
      _verifiedBackupAnchor != null &&
      migrationReview?.anchor?.encode() == _verifiedBackupAnchor;
  bool get canConfirmMigration =>
      active &&
      !busy &&
      !attached &&
      canPublishInitialMigration &&
      migrationReview?.status == RevisionMigrationStatus.readyForReview &&
      migrationBackupVerified;
  MigrationPublicationStatus? publication;
  RevisionPendingReview? pending;
  bool get canRetryPending =>
      active && attached && !busy && !enabled && pending?.retryTicket != null;
  RevisionConflictReview? conflict;
  RevisionLegacyDriftReview? drift;
  RevisionCheckpointReview? checkpoint;
  RevisionArchiveStatus? archive;
  RevisionEpochSeal? epochReview;
  EpochCarryReview? epochCarry;
  EpochPublicationStatus? epochPublication;
  bool epochInspected = false;
  bool get epochAvailable => session.epochAvailable;
  bool get epochAdopted => session.epochAdopted;
  bool get canConfirmEpoch =>
      active &&
      !busy &&
      attached &&
      !enabled &&
      epochAvailable &&
      epochReview != null &&
      (epochCarry == null ||
          epochCarry!.status == EpochCarryStatus.unchanged ||
          epochCarry!.status == EpochCarryStatus.receiveReady ||
          (epochCarry!.status == EpochCarryStatus.mergeCandidate &&
              epochCarry!.ticket != null));
  void _clearEpoch() {
    epochReview = null;
    epochCarry = null;
    epochPublication = null;
    epochInspected = false;
  }

  RevisionReplicaResult? _manualResult;
  bool failed = false;

  bool matches(MicrosoftUser? user) =>
      user != null &&
      user.tenantId == session.tenantId &&
      user.id == session.user;
  bool get active => !_closed && session.active;
  // Lifecycle operations own the session. Replica transfers check the import
  // gate separately and can run alongside committed local writes.
  bool get exclusive => _busy;
  bool get busy => _busy || (_center?.busy ?? false);
  bool get preflightOnly => RevisionAccountSyncPreview.preflightOnly;
  bool get attached => _replica != null;
  bool get enabled => _center?.enabled ?? false;
  bool get dirty => _center?.dirty ?? false;
  int get revision => _center?.revision ?? 0;
  DateTime? get lastConfirmed => _center?.lastConfirmed;
  RevisionReplicaResult? get result => _manualResult ?? _center?.result;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _perform(Future<void> Function() work) async {
    if (!active || busy || !_manualUpdateDrain.tryBegin()) return;
    _busy = true;
    failed = false;
    _changed();
    try {
      await work();
    } catch (_) {
      if (active) failed = true;
    } finally {
      _busy = false;
      _manualUpdateDrain.finish();
      if (active) _changed();
    }
  }

  void setImportGate(bool Function()? gate) {
    _importGate = active ? gate : null;
  }

  Future<void> inspectMigration() => _perform(() async {
    if (attached) return;
    _verifiedBackupAnchor = null;
    _verifiedJoinTicket = null;
    joinReview = null;
    migrationReview = null;
    publication = null;
    _clearGenesis();
    final value = await session.inspect();
    if (active) migrationReview = value;
  });

  /// Authenticate an explicitly selected encrypted recovery file. Bind the
  /// evidence to the exact reviewed legacy version, not just this account.
  /// No restore, upload, or persisted password.
  Future<void> verifyMigrationBackup(Uint8List bytes, String password) =>
      _perform(() async {
        _verifiedBackupAnchor = null;
        final reviewed = migrationReview;
        if (attached ||
            !canPublishInitialMigration ||
            reviewed?.status != RevisionMigrationStatus.readyForReview) {
          return;
        }
        final plan = await SchoolBackupService(session.repository)
            .prepare(bytes, password);
        if (!active || !plan.unchanged) return;
        final fresh = await session.inspect();
        if (!active) return;
        migrationReview = fresh;
        if (fresh.status == RevisionMigrationStatus.readyForReview &&
            fresh.anchor?.encode() == reviewed!.anchor?.encode()) {
          _verifiedBackupAnchor = fresh.anchor!.encode();
        }
      });

  Future<void> inspectJoin() => _perform(() async {
    if (attached || preflightOnly) return;
    _verifiedBackupAnchor = null;
    migrationReview = null;
    publication = null;
    _verifiedJoinTicket = null;
    joinReview = null;
    _clearGenesis();
    final reviewed = await session.inspectExisting();
    if (active) joinReview = reviewed;
  });

  Future<void> verifyJoinBackup(Uint8List bytes, String password) => _perform(
    () async {
      _verifiedJoinTicket = null;
      final reviewed = joinReview;
      if (attached || preflightOnly || reviewed?.requiresBackup != true) return;
      final plan = await SchoolBackupService(session.repository)
          .prepare(bytes, password);
      if (!active || !plan.unchanged) return;
      final fresh = await session.inspectExisting();
      if (!active) return;
      joinReview = fresh;
      if (fresh.ready && fresh.ticket == reviewed!.ticket) {
        _verifiedJoinTicket = fresh.ticket;
      }
    },
  );

  Future<void> confirmJoin() => _perform(() async {
    final reviewed = joinReview;
    if (attached ||
        preflightOnly ||
        reviewed?.ready != true ||
        (reviewed!.requiresBackup && !joinBackupVerified)) {
      return;
    }
    _verifiedJoinTicket = null;
    joinReview = null;
    final result = await session.adoptExisting(reviewed);
    if (!active) return;
    if (result == MigrationPublicationStatus.complete) {
      await _attach();
    } else {
      failed = true;
    }
  });

  Future<void> confirmMigration() => _perform(() async {
    final reviewed = migrationReview;
    if (attached ||
        !canPublishInitialMigration ||
        !migrationBackupVerified ||
        reviewed == null ||
        reviewed.status != RevisionMigrationStatus.readyForReview) {
      return;
    }
    _verifiedBackupAnchor = null;
    _verifiedJoinTicket = null;
    joinReview = null;
    migrationReview = null;
    final value = await session.publish(reviewed);
    if (!active) return;
    publication = value;
    if (value == MigrationPublicationStatus.complete) await _attach();
  });

  Future<void> attach() => _perform(_attach);
  Future<void> _attach() async {
    if (attached) return;
    final replica = await session.attach(
      writer: writer,
      mayImport: () => active && (_importGate?.call() ?? false),
    );
    if (!active) return;
    if (replica == null) {
      failed = true;
      return;
    }
    _replica = replica;
    _center = RevisionSyncCoordinator(
      runStep: replica.run,
      changes: session.changes,
      sessionActive: () => active,
      onAnalyticsResult: _reportAnalytics,
      startEnabled: false,
    );
    _center!.addListener(_changed);
  }

  /// Manual migration/review operations may replace the replica. Defer
  /// preparation until they finish; never revoke the account session here.
  UpdatePauseLease? pauseForUpdate() {
    if (!active || _busy) return null;
    final center = _center;
    return UpdatePauseGroup.tryAcquire([
      _manualUpdateDrain.tryPause,
      if (center != null) center.pauseForUpdate,
    ]);
  }

  void setEnabled(bool value) {
    if (!active || busy || !attached || _manualUpdateDrain.paused) return;
    if (value) {
      conflict = null;
      pending = null;
      drift = null;
      checkpoint = null;
      archive = null;
      _clearEpoch();
      _manualResult = null;
    }
    _center!.setEnabled(value);
  }

  Future<void> check() async {
    if (active && !busy && enabled && !_manualUpdateDrain.paused) {
      await _center!.check();
    }
  }

  void onOverviewEntered() {
    if (active && enabled && !_manualUpdateDrain.paused) {
      _center?.onOverviewEntered();
    }
  }

  void _pauseForReview() {
    _center?.setEnabled(false);
    conflict = null;
    pending = null;
    drift = null;
    checkpoint = null;
    archive = null;
    _clearEpoch();
  }

  Future<void> inspectPending() => _perform(() async {
    if (!attached) return;
    _pauseForReview();
    final value = await _replica!.inspectPending();
    if (active) pending = value;
  });

  Future<void> confirmPendingRetry(
    String ticket,
    Uint8List backup,
    String password,
  ) => _perform(() async {
    if (!attached || enabled || pending?.retryTicket != ticket) return;
    pending = null;
    final result = await _replica!.retryPending(
      ticket: ticket,
      backup: backup,
      password: password,
    );
    if (!active) return;
    _manualResult = result;
    final review = await _replica!.inspectPending();
    if (active) pending = review;
  });

  Future<void> inspectConflict() => _perform(() async {
    if (!attached) return;
    _pauseForReview();
    final value = await _replica!.previewConflict();
    if (active) conflict = value;
  });

  Future<void> resolveConflict(
    String ticket,
    Map<String, RevisionConflictChoice> choices,
  ) => _perform(() async {
    final reviewed = conflict;
    if (!attached || reviewed == null || reviewed.ticket != ticket || enabled) {
      return;
    }
    conflict = null;
    final value = await _replica!.resolveConflict(
      ticket: ticket,
      choices: choices,
    );
    if (active) _manualResult = value;
  });

  void cancelConflict() {
    if (!active || busy) return;
    conflict = null;
    _changed();
  }

  Future<void> inspectDrift() => _perform(() async {
    _pauseForReview();
    final value = await session.inspectLegacyDrift();
    if (active) drift = value;
  });

  Future<void> inspectCheckpoint() => _perform(() async {
    if (!attached) return;
    _pauseForReview();
    final value = await session.inspectCheckpoint();
    if (active) checkpoint = value;
  });

  Future<void> confirmArchive(String id) => _perform(() async {
    final reviewed = checkpoint?.checkpoint;
    if (!attached || enabled || reviewed == null || reviewed.id != id) return;
    checkpoint = null;
    final value = await session.publishArchive(reviewed);
    if (active) archive = value;
  });

  Future<void> inspectEpoch() => _perform(() async {
    if (!attached || !epochAvailable) return;
    _pauseForReview();
    final seal = await session.inspectEpoch();
    if (!active) return;
    epochReview = seal;
    epochInspected = true;
    if (seal != null) {
      final carry = await session.inspectEpochCarry(seal);
      if (active) epochCarry = carry;
    }
  });

  Future<void> confirmEpoch(
    String id,
    Uint8List backup,
    String password, {
    String? carryTicket,
  }) => _perform(() async {
    final reviewed = epochReview;
    if (!attached ||
        enabled ||
        !epochAvailable ||
        reviewed == null ||
        reviewed.id != id ||
        (epochCarry != null &&
            epochCarry!.status != EpochCarryStatus.unchanged &&
            epochCarry!.status != EpochCarryStatus.receiveReady &&
            (epochCarry!.status != EpochCarryStatus.mergeCandidate ||
                carryTicket == null ||
                epochCarry!.ticket != carryTicket)) ||
        (carryTicket != null &&
            epochCarry?.status != EpochCarryStatus.mergeCandidate)) {
      return;
    }
    _clearEpoch();
    final result = await session.confirmEpoch(
      reviewed,
      backup,
      password,
      carryTicket: carryTicket,
    );
    if (!active) return;
    epochPublication = result;
    if (result == EpochPublicationStatus.complete ||
        result == EpochPublicationStatus.carryPending) {
      // Drop stale UI status from the old generation. Auto sync remains off.
      _center?.removeListener(_changed);
      _center?.dispose();
      _center = RevisionSyncCoordinator(
        runStep: _replica!.run,
        changes: session.changes,
        sessionActive: () => active,
        onAnalyticsResult: _reportAnalytics,
        startEnabled: false,
      );
      _center!.addListener(_changed);
      _manualResult = null;
    }
  });

  void revoke() {
    if (_closed) return;
    _closed = true;
    unawaited(_manualUpdateDrain.seal());
    _importGate = null;
    _analyticsResult = null;
    session.revoke();
    _center?.removeListener(_changed);
    _center?.dispose();
    _center = null;
    _replica = null;
    _verifiedBackupAnchor = null;
    _verifiedJoinTicket = null;
    _clearGenesis();
    joinReview = null;
    migrationReview = null;
    conflict = null;
    pending = null;
    drift = null;
    checkpoint = null;
    archive = null;
    _clearEpoch();
    _manualResult = null;
    publication = null;
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    revoke();
    super.dispose();
  }
}
