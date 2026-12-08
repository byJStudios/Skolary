import '../../core/app_version.dart';

import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'backup_password_dialog.dart';
import '../../core/backup_strings.dart';
import '../../core/sync_strings.dart';

import '../../data/sync/private_web_sync_inspector.dart';
import '../../data/sync/private_web_write_recovery.dart';
import '../../data/sync/pending_write.dart';
import '../../domain/sync/manual_sync_review.dart';

/// No network on mount. Only the explicit button calls the authenticated
/// access gate's read-only callback. All results are transient.
class PrivateWebSyncInspectionPanel extends StatefulWidget {
  const PrivateWebSyncInspectionPanel({
    super.key,
    required this.language,
    required this.inspect,
  });
  final String language;
  final Future<PrivateWebSyncInspection> Function() inspect;

  @override
  State<PrivateWebSyncInspectionPanel> createState() =>
      _PrivateWebSyncInspectionPanelState();
}

class _PrivateWebSyncInspectionPanelState
    extends State<PrivateWebSyncInspectionPanel> {
  PrivateWebSyncInspection? _result;
  bool _busy = false;
  bool _prompting = false;
  bool _failed = false;
  Uint8List? _backup;
  String? _backupName;
  SyncMessage? _backupStatus;
  SyncMessage? _baseStatus;
  SyncStrings get _t => SyncStrings(widget.language);

  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _baseStatus = null;
      _result = null;
      _backup = null;
      _backupName = null;
      _backupStatus = null;
    });
    try {
      final result = await widget.inspect();
      if (mounted) setState(() => _result = result);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportCloud() async {
    final reviewed = _result;
    if (reviewed == null || !reviewed.canExportCloudBackup) return;
    await _export(
      reviewed,
      reviewed.createEncryptedCloudBackup,
      'OneDrive',
      recovery: false,
    );
  }

  Future<void> _exportRecovery(PrivateWebRecoverySnapshot source) async {
    final reviewed = _result;
    final recovery = reviewed?.writeRecovery;
    if (reviewed == null || recovery == null) return;
    await _export(
      reviewed,
      (password) => recovery.export(source, password),
      'Recovery_${source.name}',
      recovery: true,
    );
  }

  Future<void> _export(
    PrivateWebSyncInspection reviewed,
    Future<Uint8List> Function(String) create,
    String name, {
    required bool recovery,
  }) async {
    if (_busy || !identical(reviewed, _result)) return;
    setState(() {
      _busy = true;
      _prompting = true;
      _backup = null;
      _backupName = null;
      _backupStatus = null;
    });
    try {
      final password = await showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: BackupStrings(widget.language)(
            recovery
                ? BackupMessage.recoveryPassword
                : BackupMessage.cloudPassword,
          ),
          repeat: true,
          language: widget.language,
        ),
      );
      if (!mounted || password == null || !identical(reviewed, _result)) return;
      setState(() => _prompting = false);
      final bytes = await create(password);
      if (!mounted || !identical(reviewed, _result)) return;
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      setState(() {
        _backup = bytes;
        _backupName = 'Skolary_${name}_$stamp.skolarybackup';
        _backupStatus = recovery
            ? SyncMessage.writeRecoveryReady
            : SyncMessage.cloudBackupReady;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _result = null;
          _backupStatus = SyncMessage.cloudBackupFailed;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _prompting = false;
        });
      }
    }
  }

  Future<void> _saveCloudBackup() async {
    final bytes = _backup;
    final name = _backupName;
    if (_busy || bytes == null || name == null) return;
    setState(() => _busy = true);
    try {
      await XFile.fromData(
        bytes,
        name: name,
        mimeType: 'application/octet-stream',
      ).saveTo(name);
      if (mounted) {
        setState(() => _backupStatus = SyncMessage.downloadRequested);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _backupStatus = SyncMessage.downloadFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmBase() async {
    final reviewed = _result;
    if (_busy || reviewed == null || !reviewed.canConfirmInitialBaseline) {
      return;
    }
    setState(() {
      _busy = true;
      _prompting = true;
      _baseStatus = null;
    });
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_t(SyncMessage.confirmSharedBase)),
          content: Text(_t(SyncMessage.confirmBaseBody)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_t(SyncMessage.cancel)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_t(SyncMessage.confirmBase)),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true || !identical(reviewed, _result)) return;
      setState(() => _prompting = false);
      await reviewed.confirmInitialBaseline();
      if (mounted) {
        setState(() {
          _result = null;
          _backup = null;
          _backupName = null;
          _backupStatus = null;
          _baseStatus = SyncMessage.sharedBaseSaved;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _result = null;
          _backup = null;
          _backupName = null;
          _backupStatus = null;
          _baseStatus = SyncMessage.baseNotConfirmed;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _prompting = false;
        });
      }
    }
  }

  String _planText(ManualSyncAction action) => switch (action) {
    ManualSyncAction.identical => _t(SyncMessage.identicalRecords),
    ManualSyncAction.initialDownload => _t(
      JStudiosAppVersion.stableWebRelease
          ? SyncMessage.webSyncInitialImport
          : SyncMessage.initialImport,
    ),
    ManualSyncAction.initialUpload => _t(
      JStudiosAppVersion.stableWebRelease
          ? SyncMessage.webSyncInitialUpload
          : SyncMessage.initialUpload,
    ),
    ManualSyncAction.localChanges => _t(SyncMessage.localSinceBase),
    ManualSyncAction.cloudChanges => _t(SyncMessage.cloudSinceBase),
    ManualSyncAction.mergeCandidate => _t(
      JStudiosAppVersion.stableWebRelease
          ? SyncMessage.webSyncMerge
          : SyncMessage.mergeCandidate,
    ),
    ManualSyncAction.conflictingChanges => _t(SyncMessage.manualConflict),
    ManualSyncAction.noCommonBase => _t(SyncMessage.noCommonBase),
    ManualSyncAction.cloudMissing => _t(SyncMessage.confirmedCloudMissing),
    ManualSyncAction.storageInvalid => _t(SyncMessage.invalidSyncBase),
    ManualSyncAction.pendingWrite => _t(SyncMessage.unfinishedWrite),
  };

  String _tableName(String key) => switch (key) {
    'subjects' => _t(SyncMessage.subjects),
    'grades' => _t(SyncMessage.grades),
    'report_grades' => _t(SyncMessage.reportGrades),
    'attendance' => _t(SyncMessage.attendance),
    'school_schedule_templates' => _t(SyncMessage.timetableTemplates),
    'school_schedule_days' => _t(SyncMessage.timetableDays),
    'school_schedule_overrides' => _t(SyncMessage.dayOverrides),
    'school_schedule_week_versions' => _t(SyncMessage.weekVersions),
    'school_schedule_history' => _t(SyncMessage.timetableHistory),
    'school_subject_defaults' => _t(SyncMessage.subjectDefaults),
    'school_subject_labels' => _t(SyncMessage.subjectLabels),
    'school_subject_colors' => _t(SyncMessage.subjectColors),
    'school_absence_intervals' => _t(SyncMessage.timedAbsences),
    'school_assessments' => _t(SyncMessage.assessments),
    _ => key,
  };

  String _date(DateTime time) {
    final local = time.toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatShortDate(local)}, ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t(SyncMessage.preflightTitle),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(_t(SyncMessage.preflightBody)),
        const SizedBox(height: 8),
        Text(
          _t(
            JStudiosAppVersion.stableWebRelease
                ? SyncMessage.webSyncPermissionHint
                : SyncMessage.uploadDisabledHint,
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _check,
          icon: const Icon(Icons.cloud_outlined),
          label: Text(_t(SyncMessage.compareReadOnly)),
        ),
        if (_busy && !_prompting) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (_failed) ...[
          const SizedBox(height: 8),
          Text(_t(SyncMessage.comparisonFailed)),
        ],
        if (result != null) ...[
          const Divider(),
          Text(switch (result.comparison) {
            PrivateWebSyncComparison.absent => _t(SyncMessage.noSyncFile),
            PrivateWebSyncComparison.identical => _t(SyncMessage.recordsMatch),
            PrivateWebSyncComparison.different => _t(SyncMessage.recordsDiffer),
          }),
          Text(
            '${_t(SyncMessage.local)}: ${result.localRows} ${_t(SyncMessage.rows)}',
          ),
          if (result.cloudRows != null)
            Text(
              '${_t(SyncMessage.oneDrive)}: ${result.cloudRows} ${_t(SyncMessage.rows)}',
            ),
          if (result.cloudWrittenAt != null)
            Text(
              '${_t(SyncMessage.cloudSnapshot)}: ${_date(result.cloudWrittenAt!)}',
            ),
          Text('${_t(SyncMessage.pointInTime)}: ${_date(result.checkedAt)}'),
          if (result.manualReview case final plan?) ...[
            const SizedBox(height: 12),
            Text(
              _t(
                JStudiosAppVersion.stableWebRelease
                    ? SyncMessage.webSyncPlan
                    : SyncMessage.syncPlan,
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(_planText(plan.action)),
            Text(
              plan.hasVerifiedBase
                  ? _t(SyncMessage.sharedBaseAvailable)
                  : _t(SyncMessage.noVerifiedBase),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(_t(SyncMessage.compareCategories)),
              children: [
                for (final item in plan.differences)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(_tableName(item.table)),
                    subtitle: Text(
                      '${_t(SyncMessage.local)}: ${item.localRows} · OneDrive: ${item.cloudRows ?? "–"}',
                    ),
                    trailing: Icon(
                      item.differs == null
                          ? Icons.help_outline
                          : item.differs!
                          ? Icons.compare_arrows
                          : Icons.check,
                      semanticLabel: item.differs == null
                          ? _t(SyncMessage.unavailable)
                          : item.differs!
                          ? _t(SyncMessage.different)
                          : _t(SyncMessage.identical),
                    ),
                  ),
              ],
            ),
            if (result.canConfirmInitialBaseline)
              OutlinedButton.icon(
                key: const ValueKey('private-web-confirm-initial-base'),
                onPressed: _busy ? null : _confirmBase,
                icon: const Icon(Icons.verified_outlined),
                label: Text(_t(SyncMessage.confirmSharedBase)),
              ),
          ],
          if (result.writeRecovery case final recovery?) ...[
            const SizedBox(height: 12),
            Text(
              _t(SyncMessage.reviewPending),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              _t(switch (recovery.observation) {
                PendingWriteObservation.proposedPresent =>
                  SyncMessage.writeProposed,
                PendingWriteObservation.unchanged => SyncMessage.writeUnchanged,
                PendingWriteObservation.diverged => SyncMessage.writeDiverged,
              }),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (source, label) in [
                  (
                    PrivateWebRecoverySnapshot.localBefore,
                    SyncMessage.writeRecoveryLocal,
                  ),
                  if (recovery.hasPreviousCloud)
                    (
                      PrivateWebRecoverySnapshot.cloudBefore,
                      SyncMessage.writeRecoveryCloud,
                    ),
                  (
                    PrivateWebRecoverySnapshot.proposed,
                    SyncMessage.writeRecoveryProposed,
                  ),
                ])
                  OutlinedButton.icon(
                    key: ValueKey('private-web-recovery-${source.name}'),
                    onPressed: _busy ? null : () => _exportRecovery(source),
                    icon: const Icon(Icons.lock_outline),
                    label: Text(_t(label)),
                  ),
              ],
            ),
          ],
          if (result.canExportCloudBackup) ...[
            const SizedBox(height: 12),
            Text(_t(SyncMessage.cloudBackupHint)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('private-web-cloud-backup-create'),
                  onPressed: _busy ? null : _exportCloud,
                  icon: const Icon(Icons.lock_outline),
                  label: Text(_t(SyncMessage.createCloudBackup)),
                ),
                if (_backup != null &&
                    _backupName!.startsWith('Skolary_OneDrive_'))
                  FilledButton.icon(
                    key: const ValueKey('private-web-cloud-backup-download'),
                    onPressed: _busy ? null : _saveCloudBackup,
                    icon: const Icon(Icons.download),
                    label: Text(_t(SyncMessage.downloadCloudBackup)),
                  ),
              ],
            ),
          ],
        ],
        if (_backup != null && _backupName!.startsWith('Skolary_Recovery_'))
          FilledButton.icon(
            key: const ValueKey('private-web-write-recovery-download'),
            onPressed: _busy ? null : _saveCloudBackup,
            icon: const Icon(Icons.download),
            label: Text(
              BackupStrings(widget.language)(BackupMessage.saveBackup),
            ),
          ),
        if (_baseStatus != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_t(_baseStatus!)),
          ),
        if (_backupStatus != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_t(_backupStatus!)),
          ),
      ],
    );
  }
}
