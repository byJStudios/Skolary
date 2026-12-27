import 'package:material_ui/material_ui.dart';

import 'sync_strings.dart';

/// Workspace-owned protection for unsaved UI edits, including the async
/// save after a dialog closes. No data or credentials are stored here.
final class WorkspaceEditGate {
  WorkspaceEditGate({required this.canBegin, required this.onIdle});
  final bool Function() canBegin;
  final VoidCallback onIdle;
  int _count = 0;
  int _inlineExcuses = 0;
  bool get blocksModuleSwipe => _count != _inlineExcuses;
  bool _closed = false;
  bool get active => _count != 0;

  VoidCallback? tryBegin() {
    if (_closed || (!active && !canBegin())) return null;
    return holdDraft();
  }

  /// An inline form exists independently of a modal route. Hold it until
  /// disposal, even if a sync check started before the form was mounted.
  VoidCallback holdDraft({bool pristineExcuse = false}) {
    if (_closed) return () {};
    _count++;
    if (pristineExcuse) _inlineExcuses++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _count--;
      if (pristineExcuse) _inlineExcuses--;
      if (!_closed && !active) onIdle();
    };
  }

  void close() => _closed = true;
}

class WorkspaceEditScope extends InheritedWidget {
  const WorkspaceEditScope({
    super.key,
    required this.gate,
    required super.child,
  });
  final WorkspaceEditGate gate;

  static WorkspaceEditGate? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceEditScope>()?.gate;

  static Future<void> run(
    BuildContext context,
    Future<void> Function() work,
  ) async {
    final gate = maybeOf(context);
    final release = gate?.tryBegin();
    if (gate != null && release == null) {
      final language = Localizations.localeOf(context).languageCode;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(SyncStrings(language)(SyncMessage.nativeBusy)),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    try {
      await work();
    } finally {
      release?.call();
    }
  }

  @override
  bool updateShouldNotify(WorkspaceEditScope oldWidget) =>
      !identical(gate, oldWidget.gate);
}
