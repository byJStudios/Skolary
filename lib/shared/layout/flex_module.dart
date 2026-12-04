import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import 'flex_layout.dart';

/// v0.4.9: The four existing school-module placeholders share the adaptive
/// Flex engine. No grades, absences or school records are fabricated.
/// Their unchanged flat-mode content is supplied by the caller.
class JStudiosV049FlexModule extends StatelessWidget {
  const JStudiosV049FlexModule({
    super.key,
    required this.index,
    required this.settings,
    required this.texts,
    required this.onNavigate,
    required this.fallback,
  }) : assert(index >= 1 && index <= 4);

  final int index;
  final AppSettingsController settings;
  final AppStrings texts;
  final ValueChanged<int> onNavigate;
  final Widget fallback;

  static const _keys = <String>[
    'dashboard',
    'grades',
    'attendance',
    'report',
    'subjects',
    'settings',
  ];

  static const _icons = <IconData>[
    Icons.dashboard_rounded,
    Icons.school_rounded,
    Icons.event_busy_rounded,
    Icons.analytics_rounded,
    Icons.tune_rounded,
    Icons.settings_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    return JStudiosV047AdaptivePanes(
      oled: settings.themeMode == AppThemeMode.oled,
      fallback: KeyedSubtree(
        key: const ValueKey('v049-module-normal'),
        child: fallback,
      ),
      information: _information(context),
      controls: _controls(context),
    );
  }

  Widget _information(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      key: const ValueKey('v049-module-information'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.splitscreen_rounded, size: 20, color: colors.primary),
            const SizedBox(width: 8),
            Text(
              'Flex Mode',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_icons[index], size: 29, color: colors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                texts(_keys[index]),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          texts('comingSoon'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          texts('comingSoonHint'),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('v049-module-controls'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          texts('quickActions'),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          key: const ValueKey('v049-open-dashboard'),
          onPressed: () => onNavigate(0),
          icon: const Icon(Icons.dashboard_rounded),
          label: Text(texts('dashboard')),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          key: const ValueKey('v049-open-settings'),
          onPressed: () => onNavigate(5),
          icon: const Icon(Icons.settings_rounded),
          label: Text(texts('settings')),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var target = 1; target <= 4; target++)
              if (target != index)
                ActionChip(
                  key: ValueKey('v049-open-module-$target'),
                  avatar: Icon(_icons[target], size: 18),
                  label: Text(texts(_keys[target])),
                  onPressed: () => onNavigate(target),
                ),
          ],
        ),
      ],
    );
  }
}
