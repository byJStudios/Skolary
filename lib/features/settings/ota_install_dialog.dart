import 'ota_surface.dart';
import 'ota_text.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/design/glass_theme.dart';

import '../../core/updates/ota_install_preparation.dart';
import '../../core/updates/ota_workspace_visibility.dart';
import '../../core/updates/ota_panel_model.dart';

/// Explicit update action: download, prepare workspace, then hand off to
/// Android. The reservation remains held until a terminal platform outcome.
class OtaInstallDialog extends StatefulWidget {
  const OtaInstallDialog({
    super.key,
    required this.language,
    required this.controller,
    required this.prepare,
    required this.workspaceActive,
  });

  final String language;
  final OtaInstallModel controller;
  final OtaWorkspacePreparation prepare;
  final bool Function() workspaceActive;

  @override
  State<OtaInstallDialog> createState() => _OtaInstallDialogState();
}

class _OtaInstallDialogState extends State<OtaInstallDialog>
    with WidgetsBindingObserver {
  bool _running = true, _cancelled = false, _handoff = false;
  OtaInstallOutcome _outcome = OtaInstallOutcome.notReady;
  bool _openingSettings = false;
  OtaPreparedWorkspace? _heldAfterLaunch;

  OtaInstallModel get controller => widget.controller;
  String t(OtaText key) => key.inLanguage(widget.language);

  bool _safe() =>
      mounted &&
      !_cancelled &&
      widget.workspaceActive() &&
      ModalRoute.of(context)?.isCurrent == true &&
      otaWorkspaceVisible(WidgetsBinding.instance.lifecycleState);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run());
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The OS confirmation itself pauses this Flutter activity. Do not treat
    // that transition as a cancellation of a submitted session.
    if (_running && !_handoff && !otaWorkspaceVisible(state)) {
      _cancel();
    }
  }

  void _cancel() {
    if (!_running || _cancelled) return;
    if (mounted) setState(() => _cancelled = true);
    if (_handoff) {
      unawaited(
        controller.cancelInstallation().then((accepted) {
          if (mounted && _running && !accepted) {
            setState(() => _cancelled = false);
          }
        }),
      );
    } else {
      controller.cancel();
    }
  }

  Future<void> _run() async {
    OtaPreparedWorkspace? prepared;
    var outcome = OtaInstallOutcome.notReady;
    var stage = 'dialog_safety';
    try {
      debugPrint(
        'SKOLARY_OTA dialog_start lifecycle=${WidgetsBinding.instance.lifecycleState?.name} '
        'routeCurrent=${ModalRoute.of(context)?.isCurrent} workspaceActive=${widget.workspaceActive()}',
      );
      if (!_safe()) return;
      stage = 'download';
      if (controller.phase == OtaPhase.available) {
        await controller.download();
      }
      if (!_safe() || controller.phase != OtaPhase.staged) return;
      stage = 'workspace_preparation';
      prepared = await widget.prepare(
        _safe,
        controller.verifyStagedForInstallation,
      );
      if (prepared?.quiescent != true || !_safe()) return;
      stage = 'native_handoff';
      setState(() => _handoff = true);
      outcome = await controller.installStaged(
        () => prepared!.quiescent && _safe(),
      );
    } catch (_) {
      outcome = OtaInstallOutcome.failed;
    } finally {
      try {
        if (outcome == OtaInstallOutcome.launched && mounted) {
          _heldAfterLaunch = prepared;
        } else {
          prepared?.release();
        }
      } catch (_) {
        outcome = OtaInstallOutcome.failed;
      }
      debugPrint('SKOLARY_OTA dialog_result: $stage ${outcome.name}');
      if (mounted) {
        setState(() {
          _running = false;
          _handoff = false;
          _outcome = _cancelled && outcome == OtaInstallOutcome.notReady
              ? OtaInstallOutcome.cancelled
              : outcome;
        });
      }
    }
  }

  Future<void> _settings() async {
    if (_openingSettings || !widget.workspaceActive()) return;
    setState(() => _openingSettings = true);
    final opened = await controller.openSourceSettings();
    if (!mounted) return;
    setState(() => _openingSettings = false);
    if (opened && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  String _message() => switch (_outcome) {
    OtaInstallOutcome.launched => t(OtaText.setup),
    OtaInstallOutcome.completed => t(OtaText.completed),
    OtaInstallOutcome.cancelled => t(OtaText.cancelled),
    OtaInstallOutcome.sourcePermissionRequired => t(OtaText.permission),
    OtaInstallOutcome.ended => t(OtaText.ended),
    _ => t(OtaText.failed),
  };

  @override
  void dispose() {
    _cancelled = true;
    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(_changed);
    _heldAfterLaunch?.release();
    if (_running) {
      if (_handoff) {
        unawaited(controller.cancelInstallation());
      } else {
        controller.cancel();
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_running && _heldAfterLaunch == null,
    child: OtaSurface(
      key: const ValueKey('ota-install-surface'),
      icon: const Icon(Icons.system_update_alt),
      title: Text(t(OtaText.title)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (controller.manifest case final offer?) ...[
            OtaVersions(widget.language, offer: offer),
            const SizedBox(height: 16),
          ],
          if (_running) ...[
            if (!_handoff && controller.phase == OtaPhase.downloading)
              OtaProgress(controller, widget.language)
            else
              LinearProgressIndicator(
                color: JStudiosV073GlassTheme.illustration(context),
              ),
            const SizedBox(height: 12),
            Text(
              _cancelled
                  ? t(OtaText.cancelling)
                  : _handoff
                  ? t(OtaText.starting)
                  : controller.phase == OtaPhase.downloading
                  ? t(OtaText.downloading)
                  : t(OtaText.preparing),
            ),
          ] else
            Text(_message()),
          if (controller.manifest case final offer?) ...[
            const SizedBox(height: 16),
            Text(
              t(OtaText.news),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(offer.notes[widget.language] ?? offer.notes['en']!),
          ],
        ],
      ),
      actions: [
        if (_running)
          TextButton(
            onPressed: _cancelled ? null : _cancel,
            child: Text(t(OtaText.cancel)),
          )
        else if (_heldAfterLaunch == null) ...[
          if (_outcome == OtaInstallOutcome.sourcePermissionRequired)
            FilledButton(
              onPressed: _openingSettings ? null : _settings,
              child: Text(t(OtaText.settings)),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t(OtaText.close)),
          ),
        ],
      ],
    ),
  );
}
