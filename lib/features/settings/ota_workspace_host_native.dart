import 'ota_history.dart';
import 'ota_text.dart';
import 'ota_surface.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/updates/ota_install_preparation.dart';

import '../../core/updates/ota_native_service.dart';
import '../../core/updates/ota_manifest.dart';
import '../../core/updates/ota_panel_model.dart';
import '../../core/updates/ota_workspace_coordinator.dart';
import '../../core/updates/ota_workspace_visibility.dart';

import 'ota_preparation_dialog.dart';
import 'ota_install_dialog.dart';
import 'ota_update_panel_native.dart';

class OtaWorkspaceHost extends StatefulWidget {
  const OtaWorkspaceHost({
    super.key,
    required this.enabled,
    required this.language,
    required this.safeToNotify,
    this.onOpenUpdates,
    this.prepareWorkspace,
    required this.child,
    this.openSession,
    this.ownerTokenProvider,
    this.onAnalyticsResult,
  });
  final bool enabled;
  final String language;
  final bool Function() safeToNotify;
  final VoidCallback? onOpenUpdates;
  final OtaWorkspacePreparation? prepareWorkspace;
  final Widget child;
  final Future<OtaUpdatePanelSession> Function()? openSession;
  final Future<String> Function()? ownerTokenProvider;
  final ValueChanged<bool>? onAnalyticsResult;

  @override
  State<OtaWorkspaceHost> createState() => _OtaWorkspaceHostState();
}

class OtaWorkspaceScope extends InheritedNotifier<OtaWorkspaceCoordinator> {
  const OtaWorkspaceScope({
    this.reviewStaged,
    this.installUpdate,
    this.installing = false,
    super.key,
    required super.notifier,
    required super.child,
  });
  final bool installing;
  final Future<void> Function(BuildContext)? reviewStaged;
  @override
  bool updateShouldNotify(covariant OtaWorkspaceScope oldWidget) =>
      installing != oldWidget.installing || super.updateShouldNotify(oldWidget);
  final Future<void> Function(BuildContext)? installUpdate;
  static OtaWorkspaceScope? scopeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OtaWorkspaceScope>();
  static OtaWorkspaceCoordinator? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OtaWorkspaceScope>()?.notifier;
}

class _OtaWorkspaceHostState extends State<OtaWorkspaceHost>
    with WidgetsBindingObserver {
  OtaWorkspaceCoordinator? _coordinator;
  OtaHistory? _history;
  bool _noticeQueued = false;
  Timer? _noticeRetry;
  bool _reviewing = false;
  DialogRoute<void>? _updateDialog;

  Future<void> _openUpdateDialog() async {
    final coordinator = _coordinator;
    if (!mounted ||
        coordinator == null ||
        _updateDialog != null ||
        !widget.safeToNotify()) {
      return;
    }
    final navigator = Navigator.of(context, rootNavigator: true);
    final language = widget.language;
    Widget? installation;
    final route = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, rebuild) =>
            installation ??
            OtaWorkspaceScope(
              notifier: coordinator,
              reviewStaged: widget.prepareWorkspace != null ? _review : null,
              installUpdate: widget.prepareWorkspace == null
                  ? null
                  : (ctx) => _install(
                      ctx,
                      inline: (view) => rebuild(() => installation = view),
                    ),
              child: OtaUpdatePanel(language: language, showHeading: false),
            ),
      ),
    );
    _updateDialog = route;
    try {
      await navigator.push(route);
    } finally {
      if (identical(_updateDialog, route)) _updateDialog = null;
    }
  }

  Future<void> _install(
    BuildContext dialogContext, {
    ValueChanged<Widget>? inline,
  }) async {
    final coordinator = _coordinator;
    final controller = coordinator?.controller;
    final prepare = widget.prepareWorkspace;
    if (_reviewing ||
        !mounted ||
        prepare == null ||
        controller is! OtaInstallModel ||
        !controller.canInstall ||
        controller.busy ||
        (controller.phase != OtaPhase.available &&
            controller.phase != OtaPhase.staged) ||
        ModalRoute.of(dialogContext)?.isCurrent != true) {
      return;
    }
    setState(() => _reviewing = true);
    try {
      final view = OtaInstallDialog(
        language: widget.language,
        controller: controller,
        prepare: prepare,
        workspaceActive: () =>
            mounted &&
            widget.enabled &&
            identical(_coordinator, coordinator) &&
            identical(coordinator?.controller, controller),
      );
      if (inline != null) {
        inline(view);
        await ModalRoute.of(dialogContext)!.popped;
      } else {
        await showDialog<void>(
          context: dialogContext,
          barrierDismissible: false,
          builder: (_) => view,
        );
      }
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  Future<void> _review(BuildContext dialogContext) async {
    final coordinator = _coordinator;
    final controller = coordinator?.controller;
    final prepare = widget.prepareWorkspace;
    if (_reviewing ||
        !mounted ||
        prepare == null ||
        controller is! OtaStagedInspectionModel ||
        controller.busy ||
        controller.phase != OtaPhase.staged ||
        ModalRoute.of(dialogContext)?.isCurrent != true) {
      return;
    }
    setState(() => _reviewing = true);
    try {
      await showDialog<void>(
        context: dialogContext,
        barrierDismissible: false,
        builder: (_) => OtaPreparationDialog(
          language: widget.language,
          prepare: prepare,
          workspaceActive: () =>
              mounted &&
              widget.enabled &&
              identical(_coordinator, coordinator) &&
              identical(coordinator?.controller, controller),
          verify: controller.verifyStagedForInstallation,
        ),
      );
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  void _open() {
    if (!widget.enabled) return;
    final config = OtaNativeConfiguration.fromBuild();
    final opener = widget.openSession;
    if (opener == null && config == null) return;
    final c = OtaWorkspaceCoordinator(
      openSession:
          opener ??
          () => OtaNativeSession.open(
            config!,
            ownerTokenProvider: widget.ownerTokenProvider,
          ),
      safeToNotify: () => mounted && widget.safeToNotify(),
      onAnalyticsResult: (ok) {
        if (mounted) widget.onAnalyticsResult?.call(ok);
      },
    );
    _coordinator = c;
    if (config != null) {
      final history = _history = OtaHistory(config.trust.channel.name);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _coordinator != c) return;
        unawaited(
          history.present(
            language: widget.language,
            safe: () =>
                mounted &&
                _coordinator == c &&
                _updateDialog == null &&
                widget.safeToNotify() &&
                otaWorkspaceVisible(WidgetsBinding.instance.lifecycleState),
            show: (notes) {
              final route = DialogRoute<void>(
                context: context,
                builder: (_) =>
                    OtaWelcome(widget.language, history.channel, notes),
              );
              _updateDialog = route;
              unawaited(
                Navigator.of(
                  context,
                  rootNavigator: true,
                ).push(route).whenComplete(() {
                  if (mounted && _updateDialog == route) {
                    _updateDialog = null;
                    _queueNotice();
                  }
                }),
              );
            },
          ),
        );
      });
    }

    c.addListener(_queueNotice);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(c, _coordinator)) {
        c.start(
          foreground: otaWorkspaceVisible(
            WidgetsBinding.instance.lifecycleState,
          ),
        );
      }
    });
  }

  Future<void> _release(OtaWorkspaceCoordinator c) async {
    try {
      await c.close();
    } catch (_) {}
  }

  void _detach() {
    _noticeRetry?.cancel();
    final c = _coordinator;
    _coordinator = null;
    _history = null;
    final route = _updateDialog;
    _updateDialog = null;
    if (route != null) {
      // Detach may occur during a build. Remove exactly this dialog, never
      // whichever route happens to be on top in the new workspace.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    if (c != null) {
      c.removeListener(_queueNotice);
      unawaited(_release(c));
    }
  }

  @override
  void didUpdateWidget(covariant OtaWorkspaceHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled) {
      _detach();
      _open();
    }
    _queueNotice();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = otaWorkspaceVisible(state);
    _coordinator?.setForeground(visible);
    if (visible) _queueNotice();
  }

  Future<void> _showAnnouncement(OtaManifest manifest) async {
    if (!mounted || _updateDialog != null || !widget.safeToNotify()) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    String t(OtaText key) => key.inLanguage(widget.language);
    var openRequested = false;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: true,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (dialogContext) => OtaSurface(
        key: const ValueKey('ota-update-announcement'),
        icon: const Icon(Icons.system_update_alt),
        title: Text(t(OtaText.available)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OtaVersions(widget.language, offer: manifest),
            const SizedBox(height: 16),
            Text(
              t(OtaText.news),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(manifest.notes[widget.language] ?? manifest.notes['en']!),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('ota-notice-later'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t(OtaText.later)),
          ),
          FilledButton(
            key: const ValueKey('ota-notice-open'),
            onPressed: () {
              openRequested = true;
              Navigator.of(dialogContext).pop();
            },
            child: Text(t(OtaText.view)),
          ),
        ],
      ),
    );
    _updateDialog = route;
    try {
      await navigator.push(route);
    } finally {
      if (identical(_updateDialog, route)) _updateDialog = null;
    }
    if (!openRequested || !mounted || !widget.safeToNotify()) return;
    final open = widget.onOpenUpdates;
    if (open != null) {
      open();
    } else {
      await _openUpdateDialog();
    }
  }

  void _queueNotice({bool remember = true}) {
    if (!mounted || _noticeQueued || _coordinator == null) return;
    final offer = _coordinator?.controller?.manifest;
    if (remember &&
        offer != null &&
        _coordinator?.controller?.phase == OtaPhase.available) {
      unawaited(_history?.remember(offer));
    }
    _noticeQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _noticeQueued = false;
      if (!mounted) return;
      if (_updateDialog != null) return;
      if (!widget.safeToNotify()) {
        // Startup sync or another route may finish without rebuilding the shell.
        if (_coordinator?.pendingNotice == true &&
            otaWorkspaceVisible(WidgetsBinding.instance.lifecycleState) &&
            _noticeRetry?.isActive != true) {
          _noticeRetry = Timer(
            const Duration(seconds: 1),
            () => _queueNotice(remember: false),
          );
        }
        return;
      }
      final build = _coordinator?.takeAnnouncement();
      final manifest = _coordinator?.controller?.manifest;
      if (build != null && manifest != null && manifest.build == build) {
        unawaited(_showAnnouncement(manifest));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _coordinator;
    return c == null
        ? widget.child
        : OtaWorkspaceScope(
            notifier: c,
            installing: _reviewing,
            reviewStaged: widget.prepareWorkspace != null ? _review : null,
            installUpdate: widget.prepareWorkspace != null ? _install : null,
            child: widget.child,
          );
  }
}
