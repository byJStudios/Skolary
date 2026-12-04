import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/save_document.dart';

import '../../core/microsoft_user.dart';
import '../../data/backup/school_backup_service.dart';
import '../../data/school_repository.dart';
import '../../domain/backup/school_backup_codec.dart';
import 'restore_review_dialog.dart';
import 'backup_password_dialog.dart';
import '../../core/backup_strings.dart';

/// User-initiated encrypted local export and comparison on all supported
/// platforms. Restore remains browser-only until native sync is quiescent.
/// Never uploads backups or persists passwords.
class PrivateWebBackupPanel extends StatefulWidget {
  const PrivateWebBackupPanel({
    super.key,
    required this.user,
    required this.language,
  });
  final MicrosoftUser user;
  final String language;

  @override
  State<PrivateWebBackupPanel> createState() => _PrivateWebBackupPanelState();
}

class _PrivateWebBackupPanelState extends State<PrivateWebBackupPanel> {
  bool _busy = false;
  String? _status;
  Uint8List? _download;
  String? _fileName;
  Uint8List? _portable;
  String? _portableName;
  BackupStrings get _t => BackupStrings(widget.language);

  Future<String?> _password({required String title, bool repeat = false}) =>
      showDialog<String>(
        context: context,
        builder: (_) => BackupPasswordDialog(
          title: title,
          repeat: repeat,
          language: widget.language,
        ),
      );

  Future<Uint8List?> _choose() async {
    // Android providers may expose custom extensions as arbitrary MIME
    // types. Validate the authenticated format after user selection instead.
    final file = await openFile(
      acceptedTypeGroups:
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? const []
          : [
              XTypeGroup(
                label: _t(BackupMessage.fileType),
                extensions: ['skolarybackup'],
              ),
            ],
    );
    if (file == null) return null;
    final size = await file.length();
    if (size <= 0 || size > SchoolBackupCodec.maxFileBytes) {
      throw const FormatException('Invalid backup size.');
    }
    return file.readAsBytes();
  }

  Future<void> _run(Future<void> Function(SchoolBackupService) action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    JStudiosSchoolRepository? repository;
    try {
      repository = await JStudiosSchoolRepository.open(
        tenantId: widget.user.tenantId,
        userId: widget.user.id,
      );
      if (!mounted) return;
      await action(SchoolBackupService(repository));
    } catch (_) {
      if (mounted) {
        setState(() => _status = _t(BackupMessage.operationFailed));
      }
    } finally {
      try {
        await repository?.close();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _export() => _run((service) async {
    setState(() {
      _download = null;
      _fileName = null;
    });
    final password = await _password(
      title: BackupStrings(widget.language)(BackupMessage.setPassword),
      repeat: true,
    );
    if (password == null || !mounted) return;
    final bytes = await service.export(password);
    if (!mounted) return;
    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    setState(() {
      _download = bytes;
      _fileName = 'Skolary_$stamp.skolarybackup';
      _status = _t(BackupMessage.encryptedReady);
    });
  });

  Future<void> _preparePortable() async {
    if (_busy) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t(BackupMessage.exportSchool)),
        content: Text(_t(BackupMessage.portableWarning)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t(BackupMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t(BackupMessage.createExport)),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    await _run((service) async {
      setState(() {
        _portable = null;
        _portableName = null;
      });
      final bytes = await service.exportPortable();
      if (!mounted) return;
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      setState(() {
        _portable = bytes;
        _portableName = 'Skolary_Export_$stamp.zip';
        _status = _t(BackupMessage.portableReady);
      });
    });
  }

  Future<void> _save({bool portable = false}) async {
    final bytes = portable ? _portable : _download;
    final name = portable ? _portableName : _fileName;
    if (bytes == null || name == null || _busy) return;
    setState(() => _busy = true);
    try {
      final saved = await saveDocument(
        bytes: bytes,
        name: name,
        mimeType: portable ? 'application/zip' : 'application/octet-stream',
        extension: portable ? 'zip' : 'skolarybackup',
        label: portable ? 'ZIP' : _t(BackupMessage.fileType),
        stillAllowed: () => mounted,
      );
      if (!saved) return;
      if (mounted) {
        setState(
          () => _status = portable
              ? _t(BackupMessage.portableSaveRequested)
              : _t(BackupMessage.backupSaveRequested),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _status = _t(BackupMessage.saveFailed));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<RestoreReviewAction?> _review(SchoolRestorePlan plan) =>
      showDialog<RestoreReviewAction>(
        context: context,
        builder: (_) => RestoreReviewDialog(
          language: widget.language,
          createdAt: plan.createdAt,
          currentRows: plan.currentRows,
          incomingRows: plan.incomingRows,
          requiresRescue: plan.requiresRescue,
        ),
      );

  Future<Uint8List?> _createRecovery(
    SchoolBackupService service,
    String password,
  ) async {
    final bytes = await service.export(password);
    if (!mounted) return null;
    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final name = 'Skolary_Recovery_$stamp.skolarybackup';
    return showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RecoveryDownloadDialog(
        language: widget.language,
        fileName: name,
        download: () async {
          if (!await saveDocument(
            bytes: bytes,
            name: name,
            mimeType: 'application/octet-stream',
            extension: 'skolarybackup',
            label: _t(BackupMessage.fileType),
            stillAllowed: () => mounted,
          )) {
            throw StateError('Recovery download cancelled');
          }
        },
        select: _choose,
      ),
    );
  }

  Future<void> _verify() => _run((service) async {
    final incoming = await _choose();
    if (incoming == null || !mounted) return;
    final password = await _password(
      title: BackupStrings(widget.language)(BackupMessage.backupPassword),
    );
    if (password == null || !mounted) return;
    final equal = await service.matchesCurrent(incoming, password);
    if (!mounted) return;
    setState(
      () => _status = equal
          ? _t(BackupMessage.authenticatedEqual)
          : _t(BackupMessage.authenticatedDifferent),
    );
  });

  Future<void> _restore() => _run((service) async {
    if (!kIsWeb) return;
    final incoming = await _choose();
    if (incoming == null || !mounted) return;
    final password = await _password(
      title: BackupStrings(widget.language)(BackupMessage.backupPassword),
    );
    if (password == null || !mounted) return;
    final plan = await service.prepare(incoming, password);
    if (!mounted) return;
    if (plan.unchanged) {
      setState(() => _status = _t(BackupMessage.matchesCurrent));
      return;
    }
    final action = await _review(plan);
    if (action == null || !mounted) return;
    Uint8List? rescue;
    String? rescuePassword;
    if (plan.requiresRescue) {
      switch (action) {
        case RestoreReviewAction.createRecovery:
          rescue = await _createRecovery(service, password);
          rescuePassword = password;
        case RestoreReviewAction.chooseRecovery:
          rescue = await _choose();
          if (rescue == null || !mounted) return;
          rescuePassword = await _password(
            title: BackupStrings(widget.language)(
              BackupMessage.recoveryPassword,
            ),
          );
        case RestoreReviewAction.restore:
          return;
      }
      if (rescue == null || rescuePassword == null || !mounted) return;
    } else if (action != RestoreReviewAction.restore) {
      return;
    }
    await service.restore(plan, rescue: rescue, rescuePassword: rescuePassword);
    if (mounted) {
      setState(() {
        _download = null;
        _fileName = null;
        _portable = null;
        _portableName = null;
        _status = _t(BackupMessage.restoreComplete);
      });
    }
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Text(
        _t(BackupMessage.portabilityTitle),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 6),
      Text(_t(BackupMessage.portabilityHint)),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('school-portable-export-create'),
            onPressed: _busy ? null : _preparePortable,
            icon: const Icon(Icons.folder_zip_outlined),
            label: Text(_t(BackupMessage.createDataExport)),
          ),
          if (_portable != null)
            FilledButton.icon(
              key: const ValueKey('school-portable-export-save'),
              onPressed: _busy ? null : () => _save(portable: true),
              icon: const Icon(Icons.download),
              label: Text(_t(BackupMessage.saveZip)),
            ),
        ],
      ),
      const SizedBox(height: 20),
      Text(
        _t(BackupMessage.encryptedTitle),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 6),
      Text(_t(BackupMessage.encryptedHint)),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('private-web-backup-create'),
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.backup_outlined),
            label: Text(_t(BackupMessage.createBackup)),
          ),
          OutlinedButton.icon(
            key: const ValueKey('school-backup-verify'),
            onPressed: _busy ? null : _verify,
            icon: const Icon(Icons.verified_outlined),
            label: Text(_t(BackupMessage.verifyBackup)),
          ),
          if (kIsWeb)
            OutlinedButton.icon(
              key: const ValueKey('private-web-backup-restore'),
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.restore_outlined),
              label: Text(_t(BackupMessage.restore)),
            ),
          if (_download != null)
            FilledButton.icon(
              key: const ValueKey('private-web-backup-download'),
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.download),
              label: Text(_t(BackupMessage.saveBackup)),
            ),
        ],
      ),
      if (_busy)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: LinearProgressIndicator(),
        ),
      if (_status != null)
        Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status!)),
    ],
  );
}
