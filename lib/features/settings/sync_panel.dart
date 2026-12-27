import 'package:material_ui/material_ui.dart';

import '../../core/app_strings.dart';
import '../../core/sync_strings.dart';

import '../../data/sync/sync_coordinator.dart';
import '../../data/sync/sync_service.dart';
import '../../core/microsoft_auth.dart';

/// One shared status owner for the settings pane and the app header.
class JStudiosV080SyncPanel extends StatefulWidget {
  const JStudiosV080SyncPanel({
    super.key,
    required this.user,
    required this.language,
    this.coordinator,
  });
  final MicrosoftUser user;
  final String language;
  final JStudiosV080SyncCoordinator? coordinator;

  @override
  State<JStudiosV080SyncPanel> createState() => _JStudiosV080SyncPanelState();
}

class _JStudiosV080SyncPanelState extends State<JStudiosV080SyncPanel> {
  JStudiosV080SyncCoordinator? _owned;
  JStudiosV080SyncCoordinator get _center => widget.coordinator ?? _owned!;

  @override
  void initState() {
    super.initState();
    if (widget.coordinator == null) {
      _owned = JStudiosV080SyncCoordinator(user: widget.user);
    }
  }

  @override
  void didUpdateWidget(covariant JStudiosV080SyncPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.id != widget.user.id ||
        oldWidget.user.tenantId != widget.user.tenantId ||
        oldWidget.coordinator != widget.coordinator) {
      _owned?.dispose();
      _owned = widget.coordinator == null
          ? JStudiosV080SyncCoordinator(user: widget.user)
          : null;
    }
  }

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _center,
    builder: (context, _) {
      final center = _center;
      final result = center.result;
      final status = center.status;
      final last = center.lastSuccessful;
      final strings = SyncStrings(widget.language);
      final colors = Theme.of(context).colorScheme;
      final accent = colors.primary.withAlpha(255);
      final outlined = OutlinedButton.styleFrom(
        foregroundColor: colors.onSurface,
        side: BorderSide(color: colors.onSurface.withAlpha(155)),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                JStudiosV080StatusPresentation.icon(status),
                color: JStudiosV080StatusPresentation.color(context, status),
              ),
              title: Text(
                JStudiosV080StatusPresentation.description(
                  result,
                  widget.language,
                ),
              ),
              subtitle: Text(
                last == null
                    ? strings(SyncMessage.nativeNoConfirmed)
                    : '${strings(SyncMessage.nativeLastSuccess)}: ${_syncDate(context, last)}',
              ),
            ),
          ),
          if (result != null &&
              result.status == JStudiosV080SyncStatus.error &&
              result.failure != NativeSyncFailure.authorization &&
              result.failure != NativeSyncFailure.connection &&
              result.outcome == null &&
              widget.language != 'de')
            _SyncDiagnostic(message: result.message, language: widget.language),
          if (center.busy) const LinearProgressIndicator(),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: outlined,
                onPressed: center.busy ? null : center.check,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(strings(SyncMessage.nativeFreshness)),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: JStudiosV080ConflictDialog.foregroundFor(
                    accent,
                  ),
                ),
                onPressed: center.busy
                    ? null
                    : () {
                        if (status == JStudiosV080SyncStatus.conflict) {
                          JStudiosV080ConflictDialog.open(
                            context,
                            center,
                            language: widget.language,
                          );
                        } else {
                          center.synchronizeManually();
                        }
                      },
                icon: const Icon(Icons.sync),
                label: Text(strings(SyncMessage.syncNow)),
              ),
              if (status == JStudiosV080SyncStatus.conflict)
                OutlinedButton.icon(
                  style: outlined,
                  onPressed: center.busy
                      ? null
                      : () => JStudiosV080ConflictDialog.open(
                          context,
                          center,
                          language: widget.language,
                        ),
                  icon: const Icon(Icons.rule_folder_outlined),
                  label: Text(strings(SyncMessage.nativeCompare)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            AppStrings(widget.language)('syncHint'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (result?.backupPath != null) ...[
            const SizedBox(height: 10),
            SelectableText(
              '${strings(SyncMessage.nativeBackupPath)}: ${result!.backupPath}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      );
    },
  );
}

class JStudiosV080StatusPresentation {
  static IconData icon(JStudiosV080SyncStatus s) => switch (s) {
    JStudiosV080SyncStatus.current => Icons.check_circle_outline,
    JStudiosV080SyncStatus.localPending => Icons.cloud_upload_outlined,
    JStudiosV080SyncStatus.cloudPending => Icons.cloud_download_outlined,
    JStudiosV080SyncStatus.conflict => Icons.warning_amber_rounded,
    JStudiosV080SyncStatus.error => Icons.cloud_off_outlined,
    JStudiosV080SyncStatus.checking ||
    JStudiosV080SyncStatus.uploading ||
    JStudiosV080SyncStatus.downloading => Icons.sync,
    _ => Icons.help_outline,
  };
  static Color color(BuildContext context, JStudiosV080SyncStatus s) =>
      switch (s) {
        JStudiosV080SyncStatus.current =>
          Theme.of(context).brightness == Brightness.dark
              ? Colors.greenAccent
              : const Color(0xFF126B3A),
        JStudiosV080SyncStatus.conflict ||
        JStudiosV080SyncStatus.error => Theme.of(context).colorScheme.error,
        JStudiosV080SyncStatus.localPending ||
        JStudiosV080SyncStatus.cloudPending =>
          Theme.of(context).brightness == Brightness.dark
              ? Colors.amberAccent
              : const Color(0xFF805400),
        _ => Theme.of(context).colorScheme.primary,
      };
  static String name(JStudiosV080SyncStatus s, {String language = 'de'}) =>
      SyncStrings(language)(switch (s) {
        JStudiosV080SyncStatus.current => SyncMessage.nativeCurrent,
        JStudiosV080SyncStatus.localPending => SyncMessage.nativeLocalPending,
        JStudiosV080SyncStatus.cloudPending => SyncMessage.nativeCloudPending,
        JStudiosV080SyncStatus.conflict => SyncMessage.nativeConflict,
        JStudiosV080SyncStatus.error => SyncMessage.nativeError,
        JStudiosV080SyncStatus.checking ||
        JStudiosV080SyncStatus.uploading ||
        JStudiosV080SyncStatus.downloading => SyncMessage.nativeBusy,
        _ => SyncMessage.nativeUnknown,
      });

  static String summary(
    JStudiosV080SyncResult? result,
    String language, {
    required bool busy,
  }) {
    final t = SyncStrings(language);
    if (busy) return t(SyncMessage.nativeBusy);
    if (result == null) return t(SyncMessage.nativeUnchecked);
    return switch (result.failure) {
      NativeSyncFailure.authorization => t(SyncMessage.nativeReconnect),
      NativeSyncFailure.connection => t(SyncMessage.nativeConnection),
      _ => name(result.status, language: language),
    };
  }

  static String description(JStudiosV080SyncResult? result, String language) {
    if (result == null) {
      return SyncStrings(language)(SyncMessage.nativeUnchecked);
    }
    if (result.failure == NativeSyncFailure.authorization ||
        result.failure == NativeSyncFailure.connection) {
      return summary(result, language, busy: false);
    }
    final outcome = result.outcome;
    if (outcome != null) {
      return SyncStrings(language)(switch (outcome) {
        NativeSyncOutcome.writeProposed => SyncMessage.writeProposed,
        NativeSyncOutcome.writeUnchanged => SyncMessage.writeUnchanged,
        NativeSyncOutcome.writeDiverged => SyncMessage.writeDiverged,
        NativeSyncOutcome.recoveryChanged => SyncMessage.recoveryChanged,
        NativeSyncOutcome.recoveryLocalChanged =>
          SyncMessage.recoveryLocalChanged,
        NativeSyncOutcome.recoveryConfirmed => SyncMessage.recoveryConfirmed,
        NativeSyncOutcome.beforeLocalChanged => SyncMessage.beforeLocalChanged,
        NativeSyncOutcome.duringLocalCloudChanged =>
          SyncMessage.duringLocalCloudChanged,
        NativeSyncOutcome.mergeRecovered => SyncMessage.mergeRecovered,
        NativeSyncOutcome.nativeBaseInvalid => SyncMessage.nativeBaseInvalid,
        NativeSyncOutcome.nativeMatch => SyncMessage.nativeMatch,
        NativeSyncOutcome.nativeUploadVerified =>
          SyncMessage.nativeUploadVerified,
        NativeSyncOutcome.nativeUploadNewEdits =>
          SyncMessage.nativeUploadNewEdits,
        NativeSyncOutcome.nativeImportOverview =>
          SyncMessage.nativeImportOverview,
        NativeSyncOutcome.nativeImportVerified =>
          SyncMessage.nativeImportVerified,
        NativeSyncOutcome.nativeMergeOverview =>
          SyncMessage.nativeMergeOverview,
        NativeSyncOutcome.nativeMergeCloudWaiting =>
          SyncMessage.nativeMergeCloudWaiting,
        NativeSyncOutcome.nativeMerged => SyncMessage.nativeMerged,
        NativeSyncOutcome.nativePreviewChanged =>
          SyncMessage.nativePreviewChanged,
        NativeSyncOutcome.nativeOverlapping => SyncMessage.nativeOverlapping,
        NativeSyncOutcome.nativeCloudResolved =>
          SyncMessage.nativeCloudResolved,
        NativeSyncOutcome.nativeCloudReplacedPending =>
          SyncMessage.nativeCloudReplacedPending,
        NativeSyncOutcome.nativeLocalVerified =>
          SyncMessage.nativeLocalVerified,
        NativeSyncOutcome.nativeCloudChanged => SyncMessage.nativeCloudChanged,
        NativeSyncOutcome.nativeEditsSaved => SyncMessage.nativeEditsSaved,
        NativeSyncOutcome.nativeNextEdits => SyncMessage.nativeNextEdits,
        NativeSyncOutcome.nativeAwaitUpload => SyncMessage.nativeAwaitUpload,
        NativeSyncOutcome.nativeAwaitDownload =>
          SyncMessage.nativeAwaitDownload,
        NativeSyncOutcome.nativeConflictUnchanged =>
          SyncMessage.nativeConflictUnchanged,
      });
    }
    if (language == 'de') return result.message;
    return name(result.status, language: language);
  }
}

class JStudiosV080SyncBadge extends StatelessWidget {
  const JStudiosV080SyncBadge({
    super.key,
    required this.center,
    required this.language,
  });
  final JStudiosV080SyncCoordinator center;
  final String language;
  SyncStrings get strings => SyncStrings(language);

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: center,
    builder: (context, _) {
      final status = center.status;
      final tooltip = JStudiosV080StatusPresentation.summary(
        center.result,
        language,
        busy: center.busy,
      );
      return IconButton(
        key: const ValueKey('v080-rc2-header-status'),
        tooltip: tooltip,
        constraints: const BoxConstraints(minWidth: 38, minHeight: 40),
        iconSize: 22,
        onPressed: () => _details(context),
        icon: center.busy
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Theme.of(context).colorScheme.primary,
                ),
              )
            : Icon(
                JStudiosV080StatusPresentation.icon(status),
                color: JStudiosV080StatusPresentation.color(context, status),
              ),
      );
    },
  );

  Future<void> _details(BuildContext context) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(strings(SyncMessage.oneDriveSync)),
      scrollable: true,
      content: AnimatedBuilder(
        animation: center,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              JStudiosV080StatusPresentation.name(
                center.status,
                language: language,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              JStudiosV080StatusPresentation.description(
                center.result,
                language,
              ),
            ),
            if (center.result != null &&
                center.result!.outcome == null &&
                language != 'de')
              _SyncDiagnostic(
                message: center.result!.message,
                language: language,
              ),
            const SizedBox(height: 8),
            Text(
              center.lastSuccessful == null
                  ? strings(SyncMessage.nativeNever)
                  : '${strings(SyncMessage.nativeLastSync)}: ${_syncDate(context, center.lastSuccessful!)}',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(strings(SyncMessage.close)),
        ),
        if (center.status == JStudiosV080SyncStatus.conflict)
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              JStudiosV080ConflictDialog.open(
                context,
                center,
                language: language,
              );
            },
            child: Text(strings(SyncMessage.nativeCompare)),
          ),
        FilledButton(
          onPressed: center.busy
              ? null
              : () {
                  Navigator.pop(dialogContext);
                  if (center.status == JStudiosV080SyncStatus.conflict) {
                    JStudiosV080ConflictDialog.open(
                      context,
                      center,
                      language: language,
                    );
                  } else {
                    center.synchronizeManually();
                  }
                },
          child: Text(strings(SyncMessage.nativeSyncAction)),
        ),
      ],
    ),
  );
}

class JStudiosV080ConflictDialog {
  /// WCAG contrast for an opaque accent, independently of custom glass colors.
  static Color foregroundFor(Color background) =>
      background.computeLuminance() > 0.179 ? Colors.black : Colors.white;

  static Future<void> open(
    BuildContext context,
    JStudiosV080SyncCoordinator center, {
    required String language,
  }) async {
    final strings = SyncStrings(language);
    if (center.busy || center.conflictDialogOpen) return;
    try {
      final preview = await center.conflictPreview();
      if (!context.mounted) return;
      if (preview == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              center.result == null
                  ? strings(SyncMessage.nativeNoPreview)
                  : '${JStudiosV080StatusPresentation.description(center.result, language)}${language == 'de' ? '' : '\n${strings(SyncMessage.nativeDiagnostics)}: ${center.result!.message}'}',
            ),
          ),
        );
        return;
      }
      final JStudiosV080SyncPreview checkedPreview = preview;
      final selected = await showDialog<JStudiosV080Resolution>(
        context: context,
        builder: (dialogContext) {
          final c = Theme.of(dialogContext).colorScheme;
          final accent = c.primary.withAlpha(255);
          final foreground = foregroundFor(accent);
          final outline = OutlinedButton.styleFrom(
            foregroundColor: c.onSurface,
            side: BorderSide(color: c.onSurface.withAlpha(155)),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          );
          return AlertDialog(
            backgroundColor: c.surfaceContainerHigh,
            title: Text(strings(SyncMessage.nativeConflictTitle)),
            scrollable: true,
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(strings(SyncMessage.nativeChoiceHint)),
                  const SizedBox(height: 12),
                  Text(
                    '${strings(SyncMessage.nativeCloudVersion)}: ${_syncDate(dialogContext, checkedPreview.cloudAt)}',
                  ),
                  const SizedBox(height: 10),
                  for (final table in const <(String, SyncMessage)>[
                    ('subjects', SyncMessage.subjects),
                    ('grades', SyncMessage.grades),
                    ('report_grades', SyncMessage.reportGrades),
                    ('attendance', SyncMessage.attendance),
                    ('school_absence_intervals', SyncMessage.timedAbsences),
                    ('school_schedule_days', SyncMessage.timetableDays),
                    ('school_schedule_week_versions', SyncMessage.weekVersions),
                    ('school_assessments', SyncMessage.assessments),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: Text(strings(table.$2))),
                          Text(
                            'L ${checkedPreview.count(checkedPreview.local, table.$1)}  ·  C ${checkedPreview.count(checkedPreview.cloud, table.$1)}',
                            style: TextStyle(
                              color: c.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    strings(SyncMessage.nativeLegend),
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                  const Divider(height: 24),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: foreground,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                    onPressed: () => Navigator.pop(
                      dialogContext,
                      JStudiosV080Resolution.cloud,
                    ),
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: Text(strings(SyncMessage.nativeTakeCloud)),
                  ),
                  const SizedBox(height: 4),
                  Text(strings(SyncMessage.nativeReplaceLocal)),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: outline,
                    onPressed: () => Navigator.pop(
                      dialogContext,
                      JStudiosV080Resolution.merge,
                    ),
                    icon: const Icon(Icons.merge_type),
                    label: Text(strings(SyncMessage.nativeSafeMerge)),
                  ),
                  const SizedBox(height: 4),
                  Text(strings(SyncMessage.nativeMergeHint)),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: outline.copyWith(
                      side: WidgetStatePropertyAll(BorderSide(color: c.error)),
                    ),
                    onPressed: () => Navigator.pop(
                      dialogContext,
                      JStudiosV080Resolution.local,
                    ),
                    icon: Icon(Icons.warning_amber_rounded, color: c.error),
                    label: Text(strings(SyncMessage.nativeReplaceCloud)),
                  ),
                  const SizedBox(height: 4),
                  Text(strings(SyncMessage.nativeReplaceWarning)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(strings(SyncMessage.cancel)),
              ),
            ],
          );
        },
      );
      if (selected == null || !context.mounted) return;
      final selectedMessage = switch (selected) {
        JStudiosV080Resolution.local => strings(SyncMessage.nativeConfirmLocal),
        JStudiosV080Resolution.cloud => strings(SyncMessage.nativeConfirmCloud),
        JStudiosV080Resolution.merge => strings(SyncMessage.nativeConfirmMerge),
      };
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(strings(SyncMessage.nativeConfirmResolution)),
          content: Text(
            '$selectedMessage\n\n${strings(SyncMessage.nativeConfirmSafety)}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(strings(SyncMessage.cancel)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(strings(SyncMessage.confirm)),
            ),
          ],
        ),
      );
      if (confirmed == true && context.mounted) {
        await center.resolve(selected, preview: checkedPreview);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings(SyncMessage.nativePreviewFailed))),
        );
      }
    } finally {
      center.endConflictPreview();
    }
  }
}

String _syncDate(BuildContext context, DateTime value) {
  final local = value.toLocal();
  final material = MaterialLocalizations.of(context);
  return '${material.formatShortDate(local)}, ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

class _SyncDiagnostic extends StatelessWidget {
  const _SyncDiagnostic({required this.message, required this.language});
  final String message, language;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        SyncStrings(language)(SyncMessage.nativeDiagnostics),
        style: Theme.of(context).textTheme.labelSmall,
      ),
      SelectableText(message, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}
