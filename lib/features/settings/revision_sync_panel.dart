import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:file_selector/file_selector.dart';

import '../../domain/backup/school_backup_codec.dart';
import 'backup_password_dialog.dart';
import '../../core/backup_strings.dart';
import '../../core/sync_strings.dart';

import '../../data/sync/revision_sync_session_controller.dart';
import '../../data/sync/synthetic_revision_genesis.dart';
import '../../data/sync/revision_migration_publisher.dart';
import '../../data/sync/revision_archive_publisher.dart';
import '../../data/sync/revision_epoch_publisher.dart';
import '../../domain/sync/revision_epoch_seal.dart';
import '../../data/sync/revision_replica_service.dart';
import '../../domain/sync/revision_conflict_review.dart';
import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_legacy_drift_review.dart';
import '../../domain/sync/revision_migration_anchor.dart';

/// No cloud access on mount. This panel requires an already authorized,
/// account-bound controller supplied by the authenticated shell owner.
class RevisionSyncPanel extends StatelessWidget {
  const RevisionSyncPanel({
    super.key,
    required this.center,
    required this.language,
  });
  final RevisionSyncSessionController center;
  final String language;
  SyncStrings get _t => SyncStrings(language);

  Future<void> _verifyBackup(BuildContext context) async {
    final reviewed = center.migrationReview;
    final join = center.joinReview;
    try {
      final file = await openFile(
        acceptedTypeGroups:
            !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? const []
            : [
                XTypeGroup(
                  label: BackupStrings(language)(BackupMessage.fileType),
                  extensions: ['skolarybackup'],
                ),
              ],
      );
      if (file == null || !context.mounted) return;
      final size = await file.length();
      if (size <= 0 || size > SchoolBackupCodec.maxFileBytes) {
        throw const FormatException('Invalid backup size.');
      }
      final bytes = await file.readAsBytes();
      if (!context.mounted ||
          !center.active ||
          (!identical(reviewed, center.migrationReview) ||
              !identical(join, center.joinReview))) {
        return;
      }
      final password = await showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: BackupStrings(language)(BackupMessage.backupPassword),
          repeat: false,
          language: language,
        ),
      );
      if (!context.mounted ||
          password == null ||
          (!identical(reviewed, center.migrationReview) ||
              !identical(join, center.joinReview))) {
        return;
      }
      if (join != null) {
        await center.verifyJoinBackup(bytes, password);
      } else {
        await center.verifyMigrationBackup(bytes, password);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t(SyncMessage.verifyBackupFailed))),
        );
      }
    }
  }

  Future<void> _confirmGenesis(
    BuildContext context, {
    bool resume = false,
  }) async {
    final initial = center.genesisReview, join = center.genesisJoinReview;
    if (!center.active ||
        center.busy ||
        center.attached ||
        !center.genesisAvailable ||
        (!resume && initial == null && join?.ready != true)) {
      return;
    }
    bool same() =>
        center.active &&
        !center.busy &&
        !center.attached &&
        identical(initial, center.genesisReview) &&
        identical(join, center.genesisJoinReview);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _t(
            resume
                ? SyncMessage.genesisResume
                : join != null
                ? SyncMessage.connectThisDevice
                : SyncMessage.genesisStart,
          ),
        ),
        content: Text(
          _t(
            resume
                ? SyncMessage.genesisResumeConsent
                : join != null
                ? SyncMessage.joinConsent
                : SyncMessage.genesisConsent,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t(SyncMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t(SyncMessage.confirm)),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted || !same()) return;
    try {
      final file = await openFile(
        acceptedTypeGroups:
            !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? const []
            : [
                XTypeGroup(
                  label: BackupStrings(language)(BackupMessage.fileType),
                  extensions: ['skolarybackup'],
                ),
              ],
      );
      if (file == null || !context.mounted || !same()) return;
      final size = await file.length();
      if (size <= 0 || size > SchoolBackupCodec.maxFileBytes) {
        throw const FormatException('Invalid backup size.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > SchoolBackupCodec.maxFileBytes) {
          throw const FormatException('Oversized backup.');
        }
        bytes.add(chunk);
      }
      if (!context.mounted || !same() || bytes.length != size) return;
      final password = await showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: BackupStrings(language)(BackupMessage.backupPassword),
          repeat: false,
          language: language,
        ),
      );
      if (password == null || !context.mounted || !same()) return;
      await center.confirmGenesis(
        bytes.takeBytes(),
        password,
        initial: resume ? null : initial,
        join: resume ? null : join,
        resume: resume,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t(SyncMessage.verifyBackupFailed))),
        );
      }
    }
  }

  Future<void> _confirmEpoch(BuildContext context) async {
    final reviewed = center.epochReview;
    final carry = center.epochCarry;
    final carryTicket = carry?.status == EpochCarryStatus.mergeCandidate
        ? carry?.ticket
        : null;
    if (reviewed == null || !center.canConfirmEpoch) return;
    bool same() =>
        center.canConfirmEpoch &&
        identical(reviewed, center.epochReview) &&
        identical(carry, center.epochCarry);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t(SyncMessage.epochConfirm)),
        content: Text(
          _t(
            carryTicket == null
                ? SyncMessage.epochConsent
                : SyncMessage.epochCarryConsent,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t(SyncMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t(SyncMessage.confirm)),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted || !same()) return;
    try {
      final file = await openFile(
        acceptedTypeGroups:
            !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? const []
            : [
                XTypeGroup(
                  label: BackupStrings(language)(BackupMessage.fileType),
                  extensions: ['skolarybackup'],
                ),
              ],
      );
      if (file == null || !context.mounted || !same()) return;
      final size = await file.length();
      if (size <= 0 || size > SchoolBackupCodec.maxFileBytes) {
        throw const FormatException('Invalid backup size.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > SchoolBackupCodec.maxFileBytes) {
          throw const FormatException('Oversized backup.');
        }
        bytes.add(chunk);
      }
      if (!context.mounted || !same() || bytes.length != size) return;
      final password = await showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: BackupStrings(language)(BackupMessage.backupPassword),
          repeat: false,
          language: language,
        ),
      );
      if (password == null || !context.mounted || !same()) return;
      await center.confirmEpoch(
        reviewed.id,
        bytes.takeBytes(),
        password,
        carryTicket: carryTicket,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t(SyncMessage.verifyBackupFailed))),
        );
      }
    }
  }

  Future<void> _confirmPendingRetry(BuildContext context) async {
    final reviewed = center.pending;
    final ticket = reviewed?.retryTicket;
    if (ticket == null || !center.canRetryPending) return;
    bool same() =>
        center.canRetryPending && identical(reviewed, center.pending);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t(SyncMessage.pendingRetry)),
        content: Text(_t(SyncMessage.pendingRetryConsent)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t(SyncMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t(SyncMessage.confirm)),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted || !same()) return;
    try {
      final file = await openFile(
        acceptedTypeGroups:
            !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? const []
            : [
                XTypeGroup(
                  label: BackupStrings(language)(BackupMessage.fileType),
                  extensions: ['skolarybackup'],
                ),
              ],
      );
      if (file == null || !context.mounted || !same()) return;
      final size = await file.length();
      if (size <= 0 || size > SchoolBackupCodec.maxFileBytes) {
        throw const FormatException('Invalid backup size.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > SchoolBackupCodec.maxFileBytes) {
          throw const FormatException('Oversized backup.');
        }
        bytes.add(chunk);
      }
      if (!context.mounted || !same() || bytes.length != size) return;
      final password = await showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: BackupStrings(language)(BackupMessage.backupPassword),
          repeat: false,
          language: language,
        ),
      );
      if (password == null || !context.mounted || !same()) return;
      await center.confirmPendingRetry(ticket, bytes.takeBytes(), password);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t(SyncMessage.verifyBackupFailed))),
        );
      }
    }
  }

  String _epochCarry(EpochCarryStatus? status) => switch (status) {
    null || EpochCarryStatus.unchanged => _t(SyncMessage.epochReady),
    EpochCarryStatus.receiveReady => _t(SyncMessage.epochReceive),
    EpochCarryStatus.mergeCandidate => _t(SyncMessage.epochCarryReady),
    EpochCarryStatus.conflict => _t(SyncMessage.epochDiverged),
    _ => _t(SyncMessage.epochBlocked),
  };

  String _genesisJoin(GenesisJoinStatus status) => switch (status) {
    GenesisJoinStatus.current => _t(SyncMessage.joinCurrent),
    GenesisJoinStatus.root => _t(SyncMessage.genesisJoinRoot),
    GenesisJoinStatus.empty => _t(SyncMessage.joinEmpty),
    GenesisJoinStatus.diverged => _t(SyncMessage.joinDiverged),
    GenesisJoinStatus.conflict => _t(SyncMessage.joinConflict),
    GenesisJoinStatus.unavailable => _t(SyncMessage.genesisUnavailable),
  };

  Future<void> _confirmJoin(BuildContext context) async {
    final reviewed = center.joinReview;
    if (!center.canConfirmJoin || reviewed == null) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t(SyncMessage.connectThisDevice)),
        content: Text(_t(SyncMessage.joinConsent)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t(SyncMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t(SyncMessage.connectAction)),
          ),
        ],
      ),
    );
    if (context.mounted &&
        accepted == true &&
        identical(center.joinReview, reviewed)) {
      await center.confirmJoin();
    }
  }

  String _join(RevisionJoinStatus status) => switch (status) {
    RevisionJoinStatus.readyCurrent => _t(SyncMessage.joinCurrent),
    RevisionJoinStatus.readyLegacy => _t(SyncMessage.joinLegacy),
    RevisionJoinStatus.readyEmpty => _t(SyncMessage.joinEmpty),
    RevisionJoinStatus.missing => _t(SyncMessage.joinMissing),
    RevisionJoinStatus.diverged => _t(SyncMessage.joinDiverged),
    RevisionJoinStatus.conflict => _t(SyncMessage.joinConflict),
    RevisionJoinStatus.blocked => _t(SyncMessage.joinBlocked),
  };

  Future<void> _confirm(BuildContext context) async {
    final reviewed = center.migrationReview;
    if (!center.canConfirmMigration ||
        reviewed?.status != RevisionMigrationStatus.readyForReview) {
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t(SyncMessage.confirmMigration)),
        content: Text(_t(SyncMessage.migrationConsent)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t(SyncMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t(SyncMessage.confirm)),
          ),
        ],
      ),
    );
    if (context.mounted &&
        accepted == true &&
        identical(center.migrationReview, reviewed)) {
      await center.confirmMigration();
    }
  }

  Future<void> _archive(BuildContext context) async {
    final reviewed = center.checkpoint?.checkpoint;
    if (reviewed == null) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t(SyncMessage.archiveHistory)),
        content: Text(
          _t.count(SyncMessage.archiveConsent, reviewed.sizes.length),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t(SyncMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t(SyncMessage.archiveAction)),
          ),
        ],
      ),
    );
    if (context.mounted &&
        accepted == true &&
        center.checkpoint?.checkpoint?.id == reviewed.id) {
      await center.confirmArchive(reviewed.id);
    }
  }

  String _archiveStatus(RevisionArchiveStatus status) => switch (status) {
    RevisionArchiveStatus.complete => _t(SyncMessage.archiveComplete),
    RevisionArchiveStatus.unconfirmed => _t(SyncMessage.archiveUnconfirmed),
    RevisionArchiveStatus.stale => _t(SyncMessage.archiveStale),
    _ => _t(SyncMessage.archiveBlocked),
  };

  Future<void> _conflicts(BuildContext context) async {
    await center.inspectConflict();
    final review = center.conflict;
    if (!context.mounted || review == null || !center.active) return;
    final choices = await showDialog<Map<String, RevisionConflictChoice>>(
      context: context,
      builder: (_) =>
          RevisionConflictDialog(review: review, language: language),
    );
    if (!context.mounted ||
        !center.active ||
        center.conflict?.ticket != review.ticket) {
      return;
    }
    if (choices == null) {
      center.cancelConflict();
    } else {
      await center.resolveConflict(review.ticket, choices);
    }
  }

  String _migration(RevisionMigrationStatus status) => switch (status) {
    RevisionMigrationStatus.readyForReview => _t(SyncMessage.migrationReady),
    RevisionMigrationStatus.localDiverged => _t(SyncMessage.migrationDiverged),
    RevisionMigrationStatus.legacyMissing => _t(SyncMessage.migrationMissing),
    RevisionMigrationStatus.legacyChanged => _t(SyncMessage.migrationChanged),
    RevisionMigrationStatus.pendingLegacyWrite => _t(
      SyncMessage.migrationPending,
    ),
    RevisionMigrationStatus.blocked => _t(SyncMessage.migrationBlocked),
  };
  String _publication(MigrationPublicationStatus status) => switch (status) {
    MigrationPublicationStatus.complete => _t(SyncMessage.migrationComplete),
    MigrationPublicationStatus.manifestUnconfirmed => _t(
      SyncMessage.manifestUnconfirmed,
    ),
    MigrationPublicationStatus.rootUnconfirmed => _t(
      SyncMessage.rootUnconfirmed,
    ),
    MigrationPublicationStatus.competingManifest => _t(
      SyncMessage.competingManifest,
    ),
    MigrationPublicationStatus.legacyChanged => _t(
      SyncMessage.publicationLegacyChanged,
    ),
    _ => _t(SyncMessage.publicationUnconfirmed),
  };
  String _pending(RevisionPendingStatus status) => switch (status) {
    RevisionPendingStatus.none => _t(SyncMessage.pendingNone),
    RevisionPendingStatus.writeUnconfirmed => _t(
      SyncMessage.pendingWriteUnconfirmed,
    ),
    RevisionPendingStatus.writeVerified => _t(SyncMessage.pendingWriteVerified),
    RevisionPendingStatus.receiveReady => _t(SyncMessage.pendingReceiveReady),
    RevisionPendingStatus.receiveApplied => _t(
      SyncMessage.pendingReceiveApplied,
    ),
    RevisionPendingStatus.receiveDiverged => _t(
      SyncMessage.pendingReceiveDiverged,
    ),
    _ => _t(SyncMessage.pendingBlocked),
  };
  String _drift(RevisionLegacyDriftStatus status) => switch (status) {
    RevisionLegacyDriftStatus.unchanged => _t(SyncMessage.driftUnchanged),
    RevisionLegacyDriftStatus.metadataOnly => _t(SyncMessage.driftMetadata),
    RevisionLegacyDriftStatus.mergeCandidate => _t(SyncMessage.driftMerge),
    RevisionLegacyDriftStatus.rowConflict => _t(SyncMessage.driftConflict),
    RevisionLegacyDriftStatus.localDiverged => _t(SyncMessage.driftLocal),
    RevisionLegacyDriftStatus.multipleRevisionHeads => _t(
      SyncMessage.driftHeads,
    ),
    RevisionLegacyDriftStatus.legacyMissing => _t(SyncMessage.driftMissing),
    RevisionLegacyDriftStatus.legacyEmpty => _t(SyncMessage.driftEmpty),
    RevisionLegacyDriftStatus.manifestChanged => _t(SyncMessage.driftManifest),
    _ => _t(SyncMessage.driftBlocked),
  };
  String _formatDate(BuildContext context, DateTime time) {
    final local = time.toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatShortDate(local)}, ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  String statusLabel() {
    if (!center.active) return _t(SyncMessage.sessionBlocked);
    if (center.busy) return _t(SyncMessage.nativeBusy);
    if (center.failed) {
      return _t(SyncMessage.operationUnconfirmed);
    }
    if (center.result?.reason == RevisionReplicaBlockReason.historyCapacity) {
      return _t(SyncMessage.historyLimit);
    }
    final status = center.result?.status;
    if (status == null ||
        status == RevisionReplicaStatus.current ||
        status == RevisionReplicaStatus.published ||
        status == RevisionReplicaStatus.received) {
      if (!center.attached) return _t(SyncMessage.nativeNotSetUp);
      if (!center.enabled) return _t(SyncMessage.readyPaused);
      if (center.dirty) return _t(SyncMessage.nativeLocalPending);
    }
    return switch (status) {
      RevisionReplicaStatus.current => _t(SyncMessage.current),
      RevisionReplicaStatus.published => _t(SyncMessage.revisionPublished),
      RevisionReplicaStatus.received => _t(SyncMessage.revisionReceived),
      RevisionReplicaStatus.conflict => _t(SyncMessage.conflict),
      RevisionReplicaStatus.pending => _t(SyncMessage.confirmationPending),
      RevisionReplicaStatus.paused => _t(SyncMessage.readyPaused),
      RevisionReplicaStatus.blocked => _t(switch (center.result?.reason) {
        RevisionReplicaBlockReason.connection => SyncMessage.nativeConnection,
        RevisionReplicaBlockReason.authorization => SyncMessage.nativeReconnect,
        _ => SyncMessage.syncBlocked,
      }),
      null => _t(SyncMessage.nativeUnchecked),
    };
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: center,
    builder: (context, _) {
      final usable = center.active && !center.busy;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              center.result?.status == RevisionReplicaStatus.current &&
                      center.enabled &&
                      !center.dirty &&
                      !center.failed &&
                      !center.busy
                  ? Icons.check_circle_outline
                  : Icons.cloud_sync_outlined,
            ),
            title: Text(statusLabel()),
            subtitle: Text(
              center.lastConfirmed == null
                  ? _t(SyncMessage.nativeNoConfirmed)
                  : '${_t(SyncMessage.lastConfirmed)}: ${_formatDate(context, center.lastConfirmed!)}',
            ),
          ),
          if (center.preflightOnly) Text(_t(SyncMessage.readOnlyTest)),
          if (center.busy) const LinearProgressIndicator(),
          if (!center.attached)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (center.canAuthorizePreflight)
                  OutlinedButton(
                    onPressed: usable ? center.authorizeAndInspect : null,
                    child: Text(_t(SyncMessage.authorizeCheck)),
                  ),
                if (center.canPublishInitialMigration || center.preflightOnly)
                  OutlinedButton(
                    onPressed: usable ? center.inspectMigration : null,
                    child: Text(_t(SyncMessage.reviewMigration)),
                  ),
                OutlinedButton(
                  onPressed:
                      usable &&
                          !center.preflightOnly &&
                          (center.migrationReview?.status ==
                                  RevisionMigrationStatus.readyForReview ||
                              center.joinReview?.requiresBackup == true)
                      ? () => _verifyBackup(context)
                      : null,
                  child: Text(_t(SyncMessage.verifySavedBackup)),
                ),
                if (center.canPublishInitialMigration)
                  FilledButton(
                    onPressed: center.canConfirmMigration
                        ? () => _confirm(context)
                        : null,
                    child: Text(_t(SyncMessage.confirmMigration)),
                  ),
                OutlinedButton(
                  onPressed: usable && !center.preflightOnly
                      ? center.inspectJoin
                      : null,
                  child: Text(_t(SyncMessage.reviewHistory)),
                ),
                FilledButton(
                  onPressed: center.canConfirmJoin
                      ? () => _confirmJoin(context)
                      : null,
                  child: Text(_t(SyncMessage.connectDevice)),
                ),
                OutlinedButton(
                  onPressed: usable && !center.preflightOnly
                      ? center.attach
                      : null,
                  child: Text(_t(SyncMessage.openMigration)),
                ),
              ],
            )
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: center.enabled,
              onChanged: usable ? center.setEnabled : null,
              title: Text(_t(SyncMessage.automaticSync)),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: usable && center.enabled ? center.check : null,
                  child: Text(_t(SyncMessage.syncNow)),
                ),
                OutlinedButton(
                  onPressed: usable ? center.inspectPending : null,
                  child: Text(_t(SyncMessage.reviewPending)),
                ),
                OutlinedButton(
                  onPressed: usable ? () => _conflicts(context) : null,
                  child: Text(_t(SyncMessage.reviewConflict)),
                ),
                if (!center.epochAdopted || center.epochAvailable)
                  OutlinedButton(
                    onPressed: usable ? center.inspectCheckpoint : null,
                    child: Text(_t(SyncMessage.reviewCheckpoint)),
                  ),
                if (center.epochAvailable)
                  OutlinedButton(
                    onPressed: usable ? center.inspectEpoch : null,
                    child: Text(_t(SyncMessage.epochInspect)),
                  ),
              ],
            ),
          ],
          if (!center.attached && center.genesisAvailable) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (center.canInitializeGenesis)
                  OutlinedButton(
                    onPressed: usable
                        ? () => center.inspectGenesis(join: false)
                        : null,
                    child: Text(_t(SyncMessage.genesisReviewNew)),
                  ),
                OutlinedButton(
                  onPressed: usable
                      ? () => center.inspectGenesis(join: true)
                      : null,
                  child: Text(_t(SyncMessage.genesisReviewExisting)),
                ),
                if (center.genesisReview != null ||
                    center.genesisJoinReview?.ready == true)
                  FilledButton(
                    onPressed: usable ? () => _confirmGenesis(context) : null,
                    child: Text(
                      _t(
                        center.genesisReview != null
                            ? SyncMessage.genesisStart
                            : SyncMessage.connectDevice,
                      ),
                    ),
                  ),
                if (center.canInitializeGenesis)
                  OutlinedButton(
                    onPressed: usable
                        ? () => _confirmGenesis(context, resume: true)
                        : null,
                    child: Text(_t(SyncMessage.genesisResume)),
                  ),
              ],
            ),
            if (center.genesisReview != null)
              Text(_t(SyncMessage.genesisReady))
            else if (center.genesisJoinReview != null)
              Text(_genesisJoin(center.genesisJoinReview!.status))
            else if (center.genesisInspected)
              Text(_t(SyncMessage.genesisUnavailable)),
          ],
          if (center.genesisResult != null)
            Text(
              _t(
                center.genesisResult == GenesisStatus.complete
                    ? SyncMessage.genesisComplete
                    : SyncMessage.genesisBlocked,
              ),
            ),
          if (center.epochAdopted && !center.epochAvailable)
            Text(_t(SyncMessage.epochAdoptedHint))
          else if (center.genesisAttached && !center.epochAvailable)
            Text(_t(SyncMessage.genesisHistoryLimited))
          else if (!center.genesisAttached)
            OutlinedButton(
              onPressed: usable ? center.inspectDrift : null,
              child: Text(_t(SyncMessage.reviewLegacy)),
            ),
          if (center.joinReview != null) Text(_join(center.joinReview!.status)),
          if (center.joinReview?.requiresBackup == true)
            Text(
              center.joinBackupVerified
                  ? _t(SyncMessage.joinBackupVerified)
                  : _t(SyncMessage.verifyLocalBackup),
            ),
          if (center.migrationReview != null)
            Text(_migration(center.migrationReview!.status)),
          if (!center.preflightOnly &&
              center.migrationReview?.status ==
                  RevisionMigrationStatus.readyForReview)
            Text(
              center.migrationBackupVerified
                  ? _t(SyncMessage.migrationBackupVerified)
                  : _t(SyncMessage.migrationBackupHint),
            ),
          if (center.publication != null)
            Text(_publication(center.publication!)),
          if (center.pending != null) Text(_pending(center.pending!.status)),
          if (center.canRetryPending)
            OutlinedButton(
              onPressed: usable ? () => _confirmPendingRetry(context) : null,
              child: Text(_t(SyncMessage.pendingRetry)),
            ),
          if (center.drift != null) Text(_drift(center.drift!.status)),
          if (center.checkpoint != null)
            Text(
              center.checkpoint!.status == RevisionCheckpointStatus.ready
                  ? _t.count(
                      SyncMessage.checkpointVerified,
                      center.checkpoint!.checkpoint!.sizes.length,
                    )
                  : _t(SyncMessage.checkpointNotReady),
            ),
          if (center.checkpoint?.status == RevisionCheckpointStatus.ready)
            FilledButton(
              onPressed: usable && !center.enabled
                  ? () => _archive(context)
                  : null,
              child: Text(_t(SyncMessage.archiveHistory)),
            ),
          if (center.archive != null) Text(_archiveStatus(center.archive!)),
          if (center.epochInspected)
            Text(
              center.epochReview == null
                  ? _t(SyncMessage.epochUnavailable)
                  : _epochCarry(center.epochCarry?.status),
            ),
          if (center.canConfirmEpoch)
            FilledButton(
              onPressed: usable ? () => _confirmEpoch(context) : null,
              child: Text(_t(SyncMessage.epochConfirm)),
            ),
          if (center.epochPublication != null)
            Text(
              _t(
                center.epochPublication == EpochPublicationStatus.complete
                    ? SyncMessage.epochComplete
                    : center.epochPublication ==
                          EpochPublicationStatus.carryPending
                    ? SyncMessage.epochCarryPending
                    : SyncMessage.epochBlocked,
              ),
            ),
          const SizedBox(height: 8),
          Text(
            _t(SyncMessage.reviewPauseHint),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    },
  );
}

class RevisionSyncBadge extends StatelessWidget {
  const RevisionSyncBadge({
    super.key,
    required this.center,
    required this.onPressed,
    required this.language,
  });
  final RevisionSyncSessionController center;
  final VoidCallback onPressed;
  final String language;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: center,
    builder: (context, _) {
      final status = center.result?.status;
      final icon = center.busy
          ? Icons.sync
          : status == RevisionReplicaStatus.current &&
                center.enabled &&
                !center.dirty &&
                !center.failed
          ? Icons.check_circle_outline
          : status == RevisionReplicaStatus.blocked ||
                status == RevisionReplicaStatus.conflict
          ? Icons.warning_amber_rounded
          : Icons.cloud_sync_outlined;
      return IconButton(
        key: const ValueKey('revision-sync-header'),
        icon: Icon(icon),
        tooltip: SyncStrings(language)(SyncMessage.oneDriveSync),
        onPressed: onPressed,
      );
    },
  );
}

/// Every collision is explicitly selected. No preselection, no 'replace all'.
class RevisionConflictDialog extends StatefulWidget {
  const RevisionConflictDialog({
    super.key,
    required this.review,
    required this.language,
  });
  final RevisionConflictReview review;
  final String language;
  @override
  State<RevisionConflictDialog> createState() => _RevisionConflictDialogState();
}

class _RevisionConflictDialogState extends State<RevisionConflictDialog> {
  final choices = <String, RevisionConflictChoice>{};
  SyncStrings get _t => SyncStrings(widget.language);
  String _row(Map<String, Object?>? row) => row == null
      ? _t(SyncMessage.deletedAbsent)
      : const JsonEncoder.withIndent('  ').convert(row);
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_t(SyncMessage.revisionConflicts)),
    scrollable: true,
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_t(SyncMessage.conflictChoiceHint)),
          for (final conflict in widget.review.conflicts) ...[
            const Divider(),
            Text(
              '${conflict.table} ${conflict.identity}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(_t(SyncMessage.commonAncestor)),
            SelectableText(_row(conflict.base)),
            for (final choice in RevisionConflictChoice.values) ...[
              ChoiceChip(
                label: Text(
                  choice == RevisionConflictChoice.first
                      ? _t(SyncMessage.versionA)
                      : _t(SyncMessage.versionB),
                ),
                selected: choices[conflict.key] == choice,
                onSelected: (_) =>
                    setState(() => choices[conflict.key] = choice),
              ),
              SelectableText(
                _row(
                  choice == RevisionConflictChoice.first
                      ? conflict.first
                      : conflict.second,
                ),
              ),
            ],
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_t(SyncMessage.cancel)),
      ),
      FilledButton(
        onPressed: choices.length == widget.review.conflicts.length
            ? () => Navigator.pop(
                context,
                Map<String, RevisionConflictChoice>.of(choices),
              )
            : null,
        child: Text(_t(SyncMessage.confirmChoices)),
      ),
    ],
  );
}
