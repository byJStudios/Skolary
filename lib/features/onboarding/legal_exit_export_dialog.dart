import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/save_document.dart';

import '../../core/backup_strings.dart';
import '../../core/legal_strings.dart';

/// The ordinary workspace remains closed. The only offered operation is
/// an explicit local portable export, followed by sign-out.
class LegalExitExportDialog extends StatefulWidget {
  const LegalExitExportDialog({
    super.key,
    required this.language,
    required this.sessionActive,
    required this.create,
    required this.save,
  });
  final String language;
  final bool Function() sessionActive;
  final Future<Uint8List?> Function() create;
  final Future<bool> Function(Uint8List bytes) save;

  static Future<void> open(
    BuildContext context, {
    required String language,
    required bool Function() sessionActive,
    required Future<Uint8List?> Function() create,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => LegalExitExportDialog(
        language: language,
        sessionActive: sessionActive,
        create: create,
        save: (bytes) async {
          if (!sessionActive() || !context.mounted) return false;
          final stamp = DateTime.now()
              .toUtc()
              .toIso8601String()
              .replaceAll(':', '-')
              .replaceAll('.', '-');
          final name = 'Skolary_Export_$stamp.zip';
          return saveDocument(
            bytes: bytes,
            name: name,
            mimeType: 'application/zip',
            extension: 'zip',
            label: 'ZIP',
            stillAllowed: () => sessionActive() && context.mounted,
          );
        },
      ),
    );
  }

  @override
  State<LegalExitExportDialog> createState() => _LegalExitExportDialogState();
}

class _LegalExitExportDialogState extends State<LegalExitExportDialog> {
  bool _busy = false;
  Uint8List? _bytes;
  String? _status;
  BackupStrings get b => BackupStrings(widget.language);
  LegalStrings get t => LegalStrings(widget.language);
  Future<void> _create() async {
    if (_busy || !widget.sessionActive()) return;
    setState(() {
      _busy = true;
      _bytes = null;
      _status = null;
    });
    try {
      final result = await widget.create();
      if (!mounted || !widget.sessionActive()) return;
      setState(() {
        _bytes = result;
        _status = result == null
            ? t(LegalMessage.noLocalExport)
            : b(BackupMessage.portableReady);
      });
    } catch (_) {
      if (mounted) setState(() => _status = t(LegalMessage.exitExportFailed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final bytes = _bytes;
    if (_busy || bytes == null || !widget.sessionActive()) return;
    setState(() => _busy = true);
    try {
      final saved = await widget.save(bytes);
      if (mounted && widget.sessionActive() && saved) {
        setState(() => _status = b(BackupMessage.portableSaveRequested));
      }
    } catch (_) {
      if (mounted) setState(() => _status = b(BackupMessage.saveFailed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _bytes = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(b(BackupMessage.exportSchool)),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t(LegalMessage.exitExportBody)),
            const SizedBox(height: 12),
            Text(b(BackupMessage.portableWarning)),
            if (_status != null) ...[
              const SizedBox(height: 12),
              Text(_status!),
            ],
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const ValueKey('legal-exit-create'),
              onPressed: _busy ? null : _create,
              child: Text(b(BackupMessage.createExport)),
            ),
            if (_bytes != null)
              FilledButton(
                key: const ValueKey('legal-exit-save'),
                onPressed: _busy ? null : _save,
                child: Text(b(BackupMessage.saveZip)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('legal-exit-close'),
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(t(LegalMessage.exitSignOut)),
        ),
      ],
    ),
  );
}
