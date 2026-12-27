import 'package:material_ui/material_ui.dart';

import 'connected_row_radius.dart';
import 'reorder_lift.dart';
import '../../core/app_settings.dart';
import '../../core/design_strings.dart';
import '../../app/navigation/adaptive_navigation.dart';

/// One ordered, profile-scoped list instead of duplicated navigation code.
/// The fixed profile and More buttons are intentionally not user-sortable.
class JStudiosV074NavigationSettings extends StatefulWidget {
  const JStudiosV074NavigationSettings({
    super.key,
    required this.settings,
    required this.ids,
    required this.labels,
  });
  final AppSettingsController settings;
  final List<String> ids;
  final List<String> labels;

  @override
  State<JStudiosV074NavigationSettings> createState() =>
      _JStudiosV074NavigationSettingsState();
}

class _JStudiosV074NavigationSettingsState
    extends State<JStudiosV074NavigationSettings> {
  static const _modeKey = 'settings-module-sorting';
  bool sorting = false;
  EdgeDraggingAutoScroller? outer;
  void stopScroll() {
    outer?.stopAutoScroll();
    outer = null;
  }

  @override
  void dispose() {
    stopScroll();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    sorting =
        PageStorage.maybeOf(context)?.readState(context, identifier: _modeKey)
            as bool? ??
        sorting;
  }

  void toggleSorting() {
    setState(() => sorting = !sorting);
    PageStorage.maybeOf(context)
        ?.writeState(context, sorting, identifier: _modeKey);
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final t = DesignStrings(settings.effectiveLanguage);
    final pins = settings.pinnedNavigation;
    final order = settings.orderedNavigationIds
        .where(widget.ids.contains)
        .toList();
    final capacity = JStudiosV040Navigation.capacityForViewport(
      context,
      order.where(settings.isNavigationEnabled).length,
    );
    final visible = pins
        .where(settings.isNavigationEnabled)
        .take(capacity)
        .toList();
    final colors = Theme.of(context).colorScheme;
    final tint = Color.lerp(settings.oledGlassColor, colors.onSurface, .55)!;
    const icons = [
      Icons.dashboard_outlined,
      Icons.school_outlined,
      Icons.event_busy_outlined,
      Icons.analytics_outlined,
      Icons.tune_outlined,
      Icons.settings_outlined,
      Icons.draw_outlined,
      Icons.assignment_turned_in_outlined,
    ];
    IconData icon(String id) =>
        icons[AppSettingsController.navigationModuleIds.indexOf(id)];
    String label(String id) => widget.labels[widget.ids.indexOf(id)];
    Future<void> save(List<String> next) async {
      await settings.setPinnedNavigation(next);
      if (mounted) setState(() {});
    }

    void move(int from, int to) {
      final next = pins.toList();
      final id = next.removeAt(from);
      next.insert(to, id);
      save(next);
    }

    Widget row(String id, int index) {
      final enabled = settings.isNavigationEnabled(id);
      final mandatory = AppSettingsController.mandatoryNavigationIds.contains(
        id,
      );
      final pinned = pins.contains(id);
      final status = mandatory
          ? DesignMessage.alwaysActive
          : !enabled
          ? DesignMessage.moduleInactive
          : visible.contains(id)
          ? DesignMessage.direct
          : pinned
          ? DesignMessage.overflow
          : DesignMessage.moduleActive;
      return Padding(
        key: ValueKey('v075-rc5-nav-section-$id'),
        padding: const EdgeInsets.only(bottom: 3),
        child: Material(
          color: colors.surfaceContainerHigh,
          borderRadius: connectedRowRadius(
            first: index == 0,
            last: index == (sorting ? pins.length : order.length) - 1,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
            child: Row(
              children: [
                if (sorting)
                  ReorderableDragStartListener(
                    index: index,
                    child: const SizedBox.square(
                      dimension: 44,
                      child: Icon(Icons.drag_indicator_rounded),
                    ),
                  )
                else
                  SizedBox(
                    width: 32,
                    child: Icon(icon(id), size: 21, color: tint),
                  ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label(id),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        t(status),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (sorting) ...[
                  IconButton(
                    tooltip: WidgetsLocalizations.of(context).reorderItemUp,
                    onPressed: index > 0 ? () => move(index, index - 1) : null,
                    icon: const Icon(Icons.arrow_upward),
                  ),
                  IconButton(
                    tooltip: WidgetsLocalizations.of(context).reorderItemDown,
                    onPressed: index < pins.length - 1
                        ? () => move(index, index + 1)
                        : null,
                    icon: const Icon(Icons.arrow_downward),
                  ),
                ] else ...[
                  IconButton(
                    key: ValueKey('v074-navigation-pin-$id'),
                    tooltip: t(DesignMessage.prioritize),
                    isSelected: pinned,
                    selectedIcon: Icon(
                      Icons.push_pin,
                      color: enabled ? tint : null,
                    ),
                    icon: const Icon(Icons.push_pin_outlined),
                    onPressed: !enabled
                        ? null
                        : () => save(
                            pinned
                                ? (pins.toList()..remove(id))
                                : [...pins, id],
                          ),
                  ),
                  Semantics(
                    label: label(id),
                    child: Switch(
                      key: ValueKey('v075-rc5-module-enabled-$id'),
                      value: enabled,
                      onChanged: mandatory
                          ? null
                          : (value) async {
                              await settings.setNavigationEnabled(id, value);
                              if (mounted) setState(() {});
                            },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t(DesignMessage.navHint)),
        const SizedBox(height: 10),
        Material(
          color: settings.oledGlassColor.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(24),
          child: LayoutBuilder(
            builder: (context, box) {
              final more =
                  order.where(settings.isNavigationEnabled).length >
                  visible.length;
              final count = visible.length + (more ? 1 : 0);
              final columns = (box.maxWidth / 48).floor().clamp(1, count + 1);
              Widget position(String id, int i, Widget child) {
                final row = i ~/ columns;
                final slots = (count - row * columns).clamp(1, columns);
                return AnimatedPositioned(
                  key: ValueKey(id),
                  duration:
                      settings.reduceMotion ||
                          MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 170),
                  left: (box.maxWidth - slots * 48) / 2 + i % columns * 48,
                  top: row * 48.0,
                  width: 48,
                  height: 48,
                  child: child,
                );
              }

              return SizedBox(
                height: (count / columns).ceil() * 48.0,
                width: box.maxWidth,
                child: Stack(
                  children: [
                    for (final id in visible)
                      position(
                        id,
                        visible.indexOf(id),
                        IconButton(
                          tooltip: label(id),
                          icon: Icon(icon(id), color: tint),
                          onPressed: sorting || visible.first == id
                              ? null
                              : () => move(
                                  pins.indexOf(id),
                                  pins.indexOf(visible.first),
                                ),
                        ),
                      ),
                    if (more)
                      position(
                        'more-preview',
                        visible.length,
                        const Icon(Icons.apps_rounded),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          t.capacity(visible.length, capacity),
          key: const ValueKey('v082-pin-capacity'),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            key: const ValueKey('module-sort'),
            onPressed: pins.length < 2 && !sorting ? null : toggleSorting,
            icon: Icon(sorting ? Icons.check : Icons.reorder_rounded),
            label: Text(
              sorting
                  ? MaterialLocalizations.of(context).okButtonLabel
                  : t(DesignMessage.sortPins),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (sorting)
          Listener(
            onPointerMove: (event) => outer?.startAutoScrollIfNecessary(
              Rect.fromCenter(center: event.position, width: 36, height: 128),
            ),
            onPointerUp: (_) => stopScroll(),
            onPointerCancel: (_) => stopScroll(),
            child: ReorderableListView.builder(
              onReorderStart: (_) {
                final parent = Scrollable.maybeOf(context);
                if (parent != null) {
                  outer = EdgeDraggingAutoScroller(parent, velocityScalar: 8);
                }
              },
              onReorderEnd: (_) => stopScroll(),
              primary: false,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: (child, index, animation) => settings.reduceMotion
                  ? Material(elevation: 6, child: child)
                  : ReorderLift(animation: animation, child: child),
              itemCount: pins.length,
              onReorderItem: move,
              itemBuilder: (context, index) => row(pins[index], index),
            ),
          )
        else
          for (final id in order) row(id, order.indexOf(id)),
      ],
    );
  }
}
