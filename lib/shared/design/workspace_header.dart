import 'package:material_ui/material_ui.dart';

import 'adaptive_glass.dart';

/// Shares the actual toolbar extent with the main scrollable, leaving fixed
/// panes, modal routes and the navigation rail in their normal layout.
class WorkspaceHeader extends StatefulWidget {
  const WorkspaceHeader({super.key, required this.height, required this.child});
  final double height;
  final Widget child;

  @override
  State<WorkspaceHeader> createState() => _WorkspaceHeaderState();
}

class _WorkspaceHeaderState extends State<WorkspaceHeader> {
  final scrolled = ValueNotifier(false);
  final Set<Object> sources = {};

  void report(Object owner, bool under) {
    if (!mounted) return;
    if (under) {
      sources.add(owner);
    } else {
      sources.remove(owner);
    }
    scrolled.value = sources.isNotEmpty;
  }

  @override
  void dispose() {
    scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _HeaderScope(
    height: widget.height + MediaQuery.paddingOf(context).top,
    owner: this,
    child: widget.child,
  );
}

class _HeaderScope extends InheritedWidget {
  const _HeaderScope({
    required this.height,
    required this.owner,
    required super.child,
  });
  final double height;
  final _WorkspaceHeaderState owner;

  @override
  bool updateShouldNotify(_HeaderScope oldWidget) =>
      height != oldWidget.height || owner != oldWidget.owner;
}

class HeaderGlass extends StatelessWidget {
  const HeaderGlass({
    super.key,
    required this.surface,
    required this.opacity,
    required this.blur,
    required this.enabled,
  });
  final Color surface;
  final double opacity;
  final double blur;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_HeaderScope>()!;
    final active = JStudiosGlassPolicy.navigationEnabled(
      JStudiosRenderingExperiment.of(context),
      enabled,
      blur,
    );
    if (!active) return ColoredBox(color: surface);
    return ValueListenableBuilder<bool>(
      valueListenable: scope.owner.scrolled,
      builder: (context, scrolled, _) {
        if (!scrolled) return ColoredBox(color: surface);
        return ClipRect(
          child: BackdropFilter(
            key: const ValueKey('workspace-header-blur'),
            filter: JStudiosBlurFilters.forSigma(blur * .55),
            child: ColoredBox(
              color: surface.withValues(
                alpha: (.52 + opacity * .45).clamp(.52, .94),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Extend only the viewport upward. Matching scroll padding preserves both
/// the resting position of the first row and the original bottom clearance.
class HeaderViewport extends StatefulWidget {
  const HeaderViewport({super.key, required this.builder});
  final Widget Function(double top) builder;

  @override
  State<HeaderViewport> createState() => _HeaderViewportState();
}

class _HeaderViewportState extends State<HeaderViewport> {
  _HeaderScope? scope;
  bool under = false;

  void report(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical) return;
    final next = metrics.extentBefore > 0;
    if (under == next) return;
    under = next;
    scope?.owner.report(this, under);
  }

  @override
  void dispose() {
    final old = scope;
    if (under && old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.owner.report(this, false);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    scope = context.dependOnInheritedWidgetOfExactType<_HeaderScope>();
    final top = scope?.height ?? 0;
    if (top == 0) return widget.builder(0);
    return LayoutBuilder(
      builder: (context, bounds) {
        if (!bounds.hasBoundedHeight) return widget.builder(0);
        final height = bounds.maxHeight + top;
        return NotificationListener<ScrollMetricsNotification>(
          onNotification: (event) {
            report(event.metrics, event.depth);
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (event) {
              report(event.metrics, event.depth);
              return false;
            },
            child: OverflowBox(
              alignment: Alignment.bottomCenter,
              minHeight: height,
              maxHeight: height,
              child: widget.builder(top),
            ),
          ),
        );
      },
    );
  }
}
