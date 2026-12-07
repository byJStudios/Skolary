import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/sync_strings.dart';
import '../../core/updates/ota_install_preparation.dart';
import '../../core/updates/web_workspace_update_bridge.dart';

/// The web button is only a request. Flutter must own the real route, drain
/// admitted work, and retain every reservation until document navigation.
class WebWorkspaceUpdateHost extends StatefulWidget {
  const WebWorkspaceUpdateHost({
    super.key,
    required this.enabled,
    required this.language,
    required this.workspaceActive,
    required this.prepare,
    required this.child,
    this.bind = bindWebWorkspaceUpdate,
  });

  final bool enabled;
  final String language;
  final bool Function() workspaceActive;
  final OtaWorkspacePreparation prepare;
  final Widget child;
  final void Function() Function(WebWorkspaceUpdateHandler) bind;

  @override
  State<WebWorkspaceUpdateHost> createState() => _WebWorkspaceUpdateHostState();
}

class _WebWorkspaceUpdateHostState extends State<WebWorkspaceUpdateHost> {
  VoidCallback? _unbind;
  bool _running = false;

  void _register() {
    _unbind?.call();
    _unbind = widget.enabled ? widget.bind(_request) : null;
  }

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(covariant WebWorkspaceUpdateHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled || oldWidget.bind != widget.bind) {
      _register();
    }
  }

  bool _active() => mounted && widget.enabled && widget.workspaceActive();
  bool get _visible =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<bool> _request(
    Future<bool> Function() verify,
    bool Function() handoff,
  ) async {
    if (_running ||
        !_active() ||
        !_visible ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    _running = true;
    try {
      return await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => _WebUpdateDialog(
              language: widget.language,
              workspaceActive: () => _active() && _visible,
              prepare: widget.prepare,
              verify: verify,
              handoff: handoff,
            ),
          ) ??
          false;
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    _unbind?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _WebUpdateDialog extends StatefulWidget {
  const _WebUpdateDialog({
    required this.language,
    required this.workspaceActive,
    required this.prepare,
    required this.verify,
    required this.handoff,
  });
  final String language;
  final bool Function() workspaceActive;
  final OtaWorkspacePreparation prepare;
  final Future<bool> Function() verify;
  final bool Function() handoff;

  @override
  State<_WebUpdateDialog> createState() => _WebUpdateDialogState();
}

class _WebUpdateDialogState extends State<_WebUpdateDialog>
    with WidgetsBindingObserver {
  bool _cancelled = false, _committed = false;

  bool _safe() =>
      mounted &&
      !_cancelled &&
      widget.workspaceActive() &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_committed && state != AppLifecycleState.resumed && mounted) {
      setState(() => _cancelled = true);
    }
  }

  Future<void> _run() async {
    OtaPreparedWorkspace? prepared;
    try {
      if (!_safe()) return;
      prepared = await widget.prepare(_safe, widget.verify);
      if (prepared?.quiescent != true || !_safe()) return;
      if (widget.handoff()) {
        // Navigation normally destroys this document. Keep input blocked
        // and leases held; recover only if navigation never actually occurs.
        if (mounted) setState(() => _committed = true);
        await Future<void>.delayed(const Duration(seconds: 10));
      }
    } catch (_) {
      // The manager reports a retryable preparation failure; no restart.
    } finally {
      prepared?.release();
      if (mounted) {
        final route = ModalRoute.of(context);
        if (route?.isCurrent == true) {
          Navigator.of(context).pop(false);
        } else if (route?.isActive == true) {
          Navigator.of(context).removeRoute(route!, false);
        }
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
  Widget build(BuildContext context) {
    final t = SyncStrings(widget.language);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Skolary'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(t(SyncMessage.checking)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _cancelled || _committed
                ? null
                : () => setState(() => _cancelled = true),
            child: Text(t(SyncMessage.cancel)),
          ),
        ],
      ),
    );
  }
}
