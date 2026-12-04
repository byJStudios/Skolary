import 'package:material_ui/material_ui.dart';

import '../../core/updates/ota_install_preparation.dart';

/// Explicit, read-only rehearsal of the workspace preparation. The modal
/// stays in place until the acquired reservations have been released.
/// No installer is started by this dialog.
class OtaPreparationDialog extends StatefulWidget {
  const OtaPreparationDialog({
    super.key,
    required this.language,
    required this.prepare,
    required this.verify,
    required this.workspaceActive,
  });

  final String language;
  final OtaWorkspacePreparation prepare;
  final Future<bool> Function() verify;
  final bool Function() workspaceActive;

  @override
  State<OtaPreparationDialog> createState() => _OtaPreparationDialogState();
}

class _OtaPreparationDialogState extends State<OtaPreparationDialog>
    with WidgetsBindingObserver {
  bool _running = true, _cancelled = false, _ready = false;

  String t(String de, String en) => widget.language == 'de' ? de : en;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run();
    });
  }

  bool _safe() =>
      mounted &&
      !_cancelled &&
      widget.workspaceActive() &&
      ModalRoute.of(context)?.isCurrent == true &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_running && state != AppLifecycleState.resumed && mounted) {
      setState(() => _cancelled = true);
    }
  }

  Future<void> _run() async {
    OtaPreparedWorkspace? prepared;
    var ready = false;
    try {
      if (_safe()) {
        prepared = await widget.prepare(_safe, widget.verify);
        ready = prepared?.quiescent == true && _safe();
      }
    } catch (_) {
      ready = false;
    } finally {
      try {
        prepared?.release();
      } catch (_) {
        ready = false;
      }
      if (mounted) {
        setState(() {
          _running = false;
          _ready = ready && !_cancelled;
        });
      }
    }
  }

  @override
  void dispose() {
    _cancelled = true;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_running,
    child: AlertDialog(
      title: Text(t('Installationsprüfung', 'Installation check')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_running) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              _cancelled
                  ? t('Prüfung wird beendet …', 'Finishing check …')
                  : t(
                      'Speichervorgänge und Update-Kompatibilität werden geprüft …',
                      'Checking saved data and update compatibility …',
                    ),
            ),
          ] else if (_cancelled)
            Text(t('Prüfung abgebrochen.', 'Check cancelled.'))
          else if (_ready)
            Text(
              t(
                'Prüfung erfolgreich. Es wurde nichts installiert.',
                'Check passed. Nothing was installed.',
              ),
            )
          else
            Text(
              t(
                'Vorbereitung nicht möglich. Die App bleibt unverändert.',
                'Preparation failed. The app remains unchanged.',
              ),
            ),
        ],
      ),
      actions: [
        if (_running)
          TextButton(
            onPressed: _cancelled
                ? null
                : () => setState(() => _cancelled = true),
            child: Text(t('Abbrechen', 'Cancel')),
          )
        else
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t('Schließen', 'Close')),
          ),
      ],
    ),
  );
}
