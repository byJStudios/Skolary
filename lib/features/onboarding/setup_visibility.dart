import 'package:flutter/widgets.dart';

/// Presentation-only signal for hosts that must avoid overlaying setup.
/// Nested routes are counted by the host; no update/auth/storage permission
/// or safe-to-restart decision is derived from this scope.
class SetupVisibilityScope extends InheritedWidget {
  const SetupVisibilityScope({
    super.key,
    required this.onChange,
    required super.child,
  });

  final ValueChanged<bool> onChange;

  static Future<T> during<T>(
    BuildContext context,
    Future<T> Function() action,
  ) async {
    final scope = context.getInheritedWidgetOfExactType<SetupVisibilityScope>();
    scope?.onChange(true);
    try {
      return await action();
    } finally {
      scope?.onChange(false);
    }
  }

  @override
  bool updateShouldNotify(SetupVisibilityScope oldWidget) =>
      oldWidget.onChange != onChange;
}
