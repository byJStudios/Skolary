import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/backup_strings.dart';

enum RestoreReviewAction { restore, createRecovery, chooseRecovery }

/// The destructive action and the required recovery file are never conflated.
class RestoreReviewDialog extends StatelessWidget {
  const RestoreReviewDialog({
    super.key,
    required this.language,
    required this.createdAt,
    required this.currentRows,
    required this.incomingRows,
    required this.requiresRescue,
  });

  final String language;
  final DateTime createdAt;
  final int currentRows;
  final int incomingRows;
  final bool requiresRescue;
  BackupStrings get _t => BackupStrings(language);

  @override
  Widget build(BuildContext context) {
    final local = createdAt.toLocal();
    final dates = MaterialLocalizations.of(context);
    final date = dates.formatMediumDate(local);
    final time = dates.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    return AlertDialog(
      title: Text(_t(BackupMessage.restoreTitle)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_t.validated(date, time)),
            const SizedBox(height: 12),
            Text(_t.counts(currentRows, incomingRows)),
            const SizedBox(height: 12),
            Text(_t(BackupMessage.replaceWarning)),
            if (requiresRescue) ...[
              const SizedBox(height: 12),
              Text(_t(BackupMessage.rescueWarning)),
              const SizedBox(height: 8),
              Text(_t(BackupMessage.rescuePasswordHint)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t(BackupMessage.cancel)),
        ),
        if (requiresRescue) ...[
          OutlinedButton(
            onPressed: () =>
                Navigator.pop(context, RestoreReviewAction.chooseRecovery),
            child: Text(_t(BackupMessage.chooseRecovery)),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, RestoreReviewAction.createRecovery),
            child: Text(_t(BackupMessage.createRecovery)),
          ),
        ] else
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, RestoreReviewAction.restore),
            child: Text(_t(BackupMessage.restoreNow)),
          ),
      ],
    );
  }
}

/// Download initiation is not proof of durable storage. The user must select
/// the saved file again; the service will verify its authenticated fingerprint.
class RecoveryDownloadDialog extends StatefulWidget {
  const RecoveryDownloadDialog({
    super.key,
    required this.language,
    required this.fileName,
    required this.download,
    required this.select,
  });
  final String language;
  final String fileName;
  final Future<void> Function() download;
  final Future<Uint8List?> Function() select;

  @override
  State<RecoveryDownloadDialog> createState() => _RecoveryDownloadDialogState();
}

class _RecoveryDownloadDialogState extends State<RecoveryDownloadDialog> {
  bool _requested = false;
  bool _busy = false;
  bool _failed = false;
  BackupStrings get _t => BackupStrings(widget.language);

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.download();
      if (mounted) setState(() => _requested = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final result = await widget.select();
      if (mounted && result != null) Navigator.pop(context, result);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(_t(BackupMessage.protect)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_t(BackupMessage.downloadStep)),
            const SizedBox(height: 8),
            SelectableText(widget.fileName),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _download,
              icon: const Icon(Icons.download),
              label: Text(_t(BackupMessage.downloadRecovery)),
            ),
            const SizedBox(height: 12),
            Text(_t(BackupMessage.selectStep)),
            if (_requested) ...[
              const SizedBox(height: 8),
              Text(_t(BackupMessage.downloadRequested)),
            ],
            if (_failed) Text(_t(BackupMessage.fileError)),
            if (_busy) const LinearProgressIndicator(),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(_t(BackupMessage.cancel)),
        ),
        FilledButton(
          onPressed: _busy || !_requested ? null : _select,
          child: Text(_t(BackupMessage.verifyRestore)),
        ),
      ],
    ),
  );
}
