import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/updates/ota_panel_model.dart';
import 'ota_workspace_host_native.dart';

class OtaUpdatePanel extends StatefulWidget {
  const OtaUpdatePanel({
    super.key,
    required this.language,
    this.openSession,
    this.showHeading = true,
  });
  static bool isAvailable(BuildContext context) =>
      OtaWorkspaceScope.maybeOf(context) != null;

  final bool showHeading;
  final String language;
  final Future<OtaUpdatePanelSession> Function()? openSession;

  @override
  State<OtaUpdatePanel> createState() => _OtaUpdatePanelState();
}

class _OtaUpdatePanelState extends State<OtaUpdatePanel> {
  OtaUpdatePanelSession? _session;
  bool _opening = false;
  bool _openFailed = false;

  // New strings currently have German and English copy; other languages fall
  // back to English until their translation review.
  String t(String german, String english) =>
      widget.language == 'de' ? german : english;

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    if (_opening) return;
    if (_session == null) {
      setState(() {
        _opening = true;
        _openFailed = false;
      });
      try {
        final session = await widget.openSession!();
        if (!mounted) {
          await session.close();
          return;
        }
        _session = session;
        session.controller.addListener(_changed);
      } catch (_) {
        _openFailed = true;
      } finally {
        if (mounted) setState(() => _opening = false);
      }
    }
    if (mounted) await _session?.controller.check();
  }

  Future<void> _closeSession(OtaUpdatePanelSession session) async {
    try {
      await session.close();
    } catch (_) {
      // No app data or existing installation was changed. Do not surface
      // private file paths from a failed staging cleanup.
    }
  }

  @override
  void dispose() {
    final session = _session;
    if (session != null) {
      session.controller.removeListener(_changed);
      unawaited(_closeSession(session));
    }
    super.dispose();
  }

  String _status(OtaPhase phase) => switch (phase) {
    OtaPhase.idle => '',
    OtaPhase.checking => t('Suche nach Updates …', 'Checking for updates …'),
    OtaPhase.current => t(
      'Du verwendest die aktuelle Version.',
      'You are up to date.',
    ),
    OtaPhase.available => t('Update verfügbar', 'Update available'),
    OtaPhase.manualUpgradeRequired => t(
      'Einmalige manuelle Aktualisierung erforderlich.',
      'A one-time manual update is required.',
    ),
    OtaPhase.unavailable => t(
      'Kein Update für dieses Gerät verfügbar.',
      'No update for this device.',
    ),
    OtaPhase.rejected => t(
      'Update konnte nicht verifiziert werden.',
      'Update verification failed.',
    ),
    OtaPhase.downloading => t(
      'Update wird heruntergeladen …',
      'Downloading update …',
    ),
    OtaPhase.staged => t(
      'Download geprüft. Installation noch nicht verfügbar.',
      'Download verified. Installation is not available yet.',
    ),
    OtaPhase.failed => t(
      'Update konnte nicht geprüft oder geladen werden.',
      'Could not check or download update.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final scope = OtaWorkspaceScope.scopeOf(context);
    final workspace = scope?.notifier;
    if (workspace == null && widget.openSession == null) {
      return const SizedBox.shrink();
    }
    final c = workspace?.controller ?? _session?.controller;
    final manifest = c?.manifest;
    final busy =
        _opening || (workspace?.checking ?? false) || (c?.busy ?? false);
    final phase = c?.phase ?? OtaPhase.idle;
    final install = c is OtaInstallModel && c.canInstall
        ? scope?.installUpdate
        : null;
    final message = (_openFailed || (workspace?.failed ?? false))
        ? _status(OtaPhase.failed)
        : phase == OtaPhase.staged && install != null
        ? t('Update bereit zur Installation.', 'Update ready to install.')
        : _status(phase);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showHeading) ...[
          Row(
            children: [
              Icon(Icons.system_update_alt, color: colors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Updates', style: theme.textTheme.titleLarge),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          key: const ValueKey('ota-check'),
          onPressed: busy || phase == OtaPhase.staged
              ? null
              : (workspace?.check ?? _check),
          icon: const Icon(Icons.system_update_alt),
          label: Text(t('Nach Updates suchen', 'Check for updates')),
        ),
        if (_opening ||
            (workspace?.checking ?? false) ||
            phase == OtaPhase.checking) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
          const SizedBox(height: 4),
        ],
        if (message.isNotEmpty) ...[const SizedBox(height: 8), Text(message)],
        if (manifest != null &&
            (phase == OtaPhase.available ||
                phase == OtaPhase.downloading ||
                phase == OtaPhase.staged)) ...[
          const SizedBox(height: 8),
          Text(
            'v${manifest.version} · b${manifest.build}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 12),
          DecoratedBox(
            key: const ValueKey('ota-release-notes'),
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('Was ist neu?', "What's new?"),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    manifest.notes[widget.language] ?? manifest.notes['en']!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (phase == OtaPhase.available) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('ota-download'),
            onPressed: busy
                ? null
                : install != null
                ? () => install(context)
                : c!.download,
            icon: const Icon(Icons.download),
            label: Text(
              install != null
                  ? t('Jetzt aktualisieren', 'Update now')
                  : t('Herunterladen', 'Download'),
            ),
          ),
        ],
        if (phase == OtaPhase.downloading) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            borderRadius: const BorderRadius.all(Radius.circular(4)),
            value: c!.total > 0
                ? (c.received / c.total).clamp(0, 1).toDouble()
                : null,
          ),
          const SizedBox(height: 8),
          Text(
            '${(c.received / 1048576).toStringAsFixed(1)} / ${(c.total / 1048576).toStringAsFixed(1)} MiB',
          ),
        ],
        if (c?.cancellable == true)
          TextButton(
            onPressed: c!.cancel,
            child: Text(t('Abbrechen', 'Cancel')),
          ),
        if (phase == OtaPhase.staged && install != null)
          FilledButton.icon(
            key: const ValueKey('ota-install'),
            onPressed: busy ? null : () => install(context),
            icon: const Icon(Icons.system_update_alt),
            label: Text(t('Installieren', 'Install')),
          ),
        if (phase == OtaPhase.staged &&
            install == null &&
            scope?.reviewStaged != null)
          OutlinedButton(
            key: const ValueKey('ota-review'),
            onPressed: busy ? null : () => scope!.reviewStaged!(context),
            child: Text(t('Installation prüfen', 'Check installation')),
          ),
        if (phase == OtaPhase.staged)
          TextButton(
            onPressed: busy ? null : c!.discard,
            child: Text(t('Download entfernen', 'Remove download')),
          ),
      ],
    );
    if (!widget.showHeading) return content;
    return Card(
      key: const ValueKey('ota-update-card'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: content),
    );
  }
}
