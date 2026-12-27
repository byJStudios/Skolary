import '../../core/app_brand.dart';

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import '../../shared/layout/flex_layout.dart';

/// v0.4.9.1: bounded settings viewport in flat mode, and a compact,
/// independently scrollable controls pane in half-opened Flex Mode.
class JStudiosV048FlexSettings extends StatelessWidget {
  const JStudiosV048FlexSettings({
    super.key,
    required this.settings,
    required this.texts,
    required this.content,
  });

  final AppSettingsController settings;
  final AppStrings texts;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    return JStudiosV047AdaptivePanes(
      oled: settings.themeMode == AppThemeMode.oled,
      controlsFill: true,
      fallback: _normalSettings(context),
      information: _information(context),
      controls: content,
    );
  }

  Widget _normalSettings(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final usableWidth = constraints.maxWidth;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: usableWidth,
            height: constraints.maxHeight,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                settings.compactMode ? 16 : 24,
                0,
                settings.compactMode ? 16 : 24,
                20,
              ),
              child: SettingsIntro(
                heading: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 18),
                    Text(
                      texts('settings'),
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${SkolaryBrand.fullName} · ${settings.defaultSemester}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
                child: KeyedSubtree(
                  key: const ValueKey('v048-settings-normal'),
                  child: content,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _information(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scheme = switch (settings.themeMode) {
      AppThemeMode.system => texts('automatic'),
      AppThemeMode.light => texts('light'),
      AppThemeMode.dark => texts('dark'),
      AppThemeMode.oled => texts('oled'),
    };
    final language = settings.language == 'system'
        ? texts('automatic')
        : AppStrings.languageNames[settings.language] ?? settings.language;

    return Column(
      key: const ValueKey('v048-settings-information'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.splitscreen_rounded, color: colors.primary, size: 20),
            const SizedBox(width: 8),
            Text(
              'Flex Mode',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          texts('settings'),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 18),
        _readOnly(context, Icons.palette_outlined, texts('theme'), scheme),
        const SizedBox(height: 14),
        _readOnly(context, Icons.language_rounded, texts('language'), language),
        const SizedBox(height: 14),
        _readOnly(
          context,
          Icons.calendar_month_outlined,
          texts('semester'),
          settings.defaultSemester,
        ),
      ],
    );
  }

  Widget _readOnly(
    BuildContext context,
    IconData symbol,
    String title,
    String value,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(symbol, color: colors.primary, size: 21),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 3),
              Text(value, softWrap: true),
            ],
          ),
        ),
      ],
    );
  }
}

/// In flat layouts the heading moves with the settings sections.
class SettingsIntro extends InheritedWidget {
  const SettingsIntro({required this.heading, required super.child, super.key});
  final Widget heading;

  @override
  bool updateShouldNotify(SettingsIntro oldWidget) =>
      oldWidget.heading != heading;
}
