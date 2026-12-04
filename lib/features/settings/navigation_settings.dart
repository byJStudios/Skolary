import 'package:material_ui/material_ui.dart';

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
  late List<String> _order;
  @override
  void initState() {
    super.initState();
    _order = widget.settings.orderedNavigationIds
        .where(widget.ids.contains)
        .toList();
  }

  @override
  void didUpdateWidget(covariant JStudiosV074NavigationSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings || oldWidget.ids != widget.ids) {
      _order = widget.settings.orderedNavigationIds
          .where(widget.ids.contains)
          .toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = DesignStrings(widget.settings.effectiveLanguage);
    final pinned = widget.settings.pinnedNavigation;
    final activePins = pinned
        .where(widget.settings.isNavigationEnabled)
        .toList();
    final capacity = JStudiosV040Navigation.capacityForViewport(
      context,
      widget.ids.where(widget.settings.isNavigationEnabled).length,
    );
    final visible = activePins.take(capacity).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t(DesignMessage.navTitle),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(t(DesignMessage.navHint)),
        const SizedBox(height: 8),
        Text(
          t.capacity(visible.length, capacity),
          key: const ValueKey('v082-pin-capacity'),
        ),
        const SizedBox(height: 8),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: true,
          itemCount: _order.length,
          onReorderItem: (oldIndex, newIndex) async {
            setState(() {
              final selected = _order.removeAt(oldIndex);
              _order.insert(newIndex, selected);
            });
            await widget.settings.setPinnedNavigation(
              _order.where(pinned.contains).toList(),
            );
          },
          itemBuilder: (context, index) {
            final id = _order[index];
            final i = widget.ids.indexOf(id);
            final enabled = widget.settings.isNavigationEnabled(id);
            final mandatory = AppSettingsController.mandatoryNavigationIds
                .contains(id);
            return Column(
              key: ValueKey('v075-rc5-nav-section-$id'),
              children: [
                SwitchListTile(
                  key: ValueKey('v075-rc5-module-enabled-$id'),
                  dense: true,
                  secondary: const Icon(Icons.drag_indicator_rounded),
                  title: Text(widget.labels[i]),
                  subtitle: Text(
                    mandatory
                        ? t(DesignMessage.alwaysActive)
                        : (enabled
                              ? t(DesignMessage.moduleActive)
                              : t(DesignMessage.moduleInactive)),
                  ),
                  value: enabled,
                  onChanged: mandatory
                      ? null
                      : (value) async {
                          await widget.settings.setNavigationEnabled(id, value);
                          if (mounted) setState(() {});
                        },
                ),
                SwitchListTile(
                  key: ValueKey('v074-navigation-pin-$id'),
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 28, right: 12),
                  title: Text(t(DesignMessage.prioritize)),
                  subtitle: enabled && pinned.contains(id)
                      ? Text(
                          visible.contains(id)
                              ? t(DesignMessage.direct)
                              : t(DesignMessage.overflow),
                        )
                      : null,
                  value: pinned.contains(id),
                  onChanged: !enabled
                      ? null
                      : (value) async {
                          final updated = pinned.toList();
                          if (value) {
                            if (!updated.contains(id)) updated.add(id);
                          } else {
                            updated.remove(id);
                          }
                          await widget.settings.setPinnedNavigation(
                            _order.where(updated.contains).toList(),
                          );
                          if (mounted) setState(() {});
                        },
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
