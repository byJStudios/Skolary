import '../../shared/design/workspace_header.dart';
import '../../core/app_brand.dart';

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import '../../shared/layout/foldable_geometry.dart';

// Skolary by JStudios
// v0.4.1 - Adaptive One UI Dashboard
//
// Eine Dashboard-Komponente fuer:
// - Smartphones
// - Foldable-Cover-Displays
// - Foldable-Innendisplays
// - Tablets
// - Windows
//
// Keine simulierten Schulnoten oder Statistiken.

class JStudiosDashboard extends StatelessWidget {
  const JStudiosDashboard({
    super.key,
    required this.settings,
    required this.texts,
    required this.onNavigate,
  });

  final AppSettingsController settings;
  final AppStrings texts;
  final ValueChanged<int> onNavigate;

  bool get _oled => settings.themeMode == AppThemeMode.oled;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 600;

        final horizontalPadding = width < 600
            ? 20.0
            : width < 1000
            ? 28.0
            : 36.0;

        final usableWidth = (width - horizontalPadding * 2)
            .clamp(0.0, double.infinity)
            .toDouble();

        final shortcuts = shortcutIds(settings);
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280),
            child: HeaderViewport(
              builder: (top) => ListView(
                key: const ValueKey('v041-dashboard-scroll'),
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  top + (compact ? 18 : 26),
                  horizontalPadding,
                  compact ? 150 : 40,
                ),
                children: [
                  _header(context, compact),
                  SizedBox(height: compact ? 28 : 34),

                  if (settings.showDashboardCards)
                    _statistics(context, usableWidth),

                  if (shortcuts.isNotEmpty) ...[
                    SizedBox(height: compact ? 32 : 42),
                    _sectionHeading(context, texts('quickActions')),
                    const SizedBox(height: 17),
                    _quickActions(context, usableWidth, shortcuts),
                  ],

                  const SizedBox(height: 46),
                  _footer(context),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context, bool compact) {
    final colors = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: colors.primary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 9),
            Text(
              'JSTUDIOS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.8,
                color: colors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 15),
        Text(
          texts('dashboard'),
          key: const ValueKey('v041-dashboard-title'),
          style: TextStyle(
            fontSize: compact ? 37 : 45,
            height: 1.12,
            letterSpacing: -1.2,
            fontWeight: FontWeight.w700,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 9),
        Text(
          '${SkolaryBrand.fullName} · '
          '${settings.defaultSemester}',
          style: TextStyle(
            fontSize: compact ? 14 : 15,
            height: 1.35,
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _sectionHeading(BuildContext context, String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 23,
        letterSpacing: -0.5,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  Widget _statistics(BuildContext context, double width) {
    const spacing = 16.0;

    Widget grades(double height) => _DashboardMetric(
      key: const ValueKey('v041-stat-grades'),
      title: texts('average'),
      value: settings.hideGradePreviews ? texts('hidden') : texts('noData'),
      icon: Icons.school_rounded,
      height: height,
      primary: true,
      oled: _oled,
      onTap: () => onNavigate(1),
    );

    Widget attendance(double height) => _DashboardMetric(
      key: const ValueKey('v041-stat-attendance'),
      title: texts('absenceStats'),
      value: texts('noData'),
      icon: Icons.event_busy_rounded,
      height: height,
      oled: _oled,
      onTap: () => onNavigate(2),
    );

    Widget sync(double height) => _DashboardMetric(
      key: const ValueKey('v041-stat-sync'),
      title: texts('syncStatus'),
      value: texts('notConnected'),
      icon: Icons.cloud_off_rounded,
      height: height,
      oled: _oled,
      onTap: () => onNavigate(5),
    );

    // Grosses Innendisplay / Desktop:
    // Eine hervorgehobene Hauptkarte links,
    // zwei kleinere Informationen rechts.
    if (JStudiosV045Foldable.useBookDashboard(width)) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 5, child: grades(356)),
          const SizedBox(width: spacing),
          Expanded(
            flex: 4,
            child: Column(
              children: [
                attendance(170),
                const SizedBox(height: spacing),
                sync(170),
              ],
            ),
          ),
        ],
      );
    }

    // Breitere Smartphones / kleine Tablets:
    // Hauptkarte oben, zwei Karten darunter.
    if (width >= 540) {
      return Column(
        children: [
          grades(208),
          const SizedBox(height: spacing),
          Row(
            children: [
              Expanded(child: attendance(158)),
              const SizedBox(width: spacing),
              Expanded(child: sync(158)),
            ],
          ),
        ],
      );
    }

    // Fold-Cover-Display / normale Smartphones:
    // Jede Information bekommt ihre eigene Zeile.
    return Column(
      children: [
        grades(190),
        const SizedBox(height: spacing),
        attendance(146),
        const SizedBox(height: spacing),
        sync(146),
      ],
    );
  }

  static List<String> shortcutIds(AppSettingsController settings) =>
      settings.showQuickActions
      ? settings.enabledNavigationOrder
            .where(shortcutActions.containsKey)
            .toList()
      : const [];

  static const shortcutActions = {
    'grades': ('grades', 'openGrades', Icons.school_rounded),
    'calendar': ('attendance', 'openAbsences', Icons.event_available_rounded),
    'excuses': ('excuses', 'openExcuses', Icons.draw_outlined),
  };

  Widget _quickActions(
    BuildContext context,
    double width,
    List<String> modules,
  ) {
    final minWidth = MediaQuery.textScalerOf(context).scale(15) / 15 * 260;
    final horizontal =
        width >= minWidth * modules.length + 14 * (modules.length - 1);
    Widget action(String id) {
      final (key, label, icon) = shortcutActions[id]!;
      return _DashboardAction(
        key: ValueKey('v041-action-$key'),
        text: texts(label),
        icon: icon,
        primary: id == 'grades',
        onTap: () =>
            onNavigate(AppSettingsController.navigationModuleIds.indexOf(id)),
      );
    }

    if (!horizontal) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 11,
        children: modules.map(action).toList(),
      );
    }
    return Row(
      spacing: 14,
      children: [for (final id in modules) Expanded(child: action(id))],
    );
  }

  Widget _footer(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Row(
      children: [
        Icon(
          Icons.auto_awesome_rounded,
          size: 15,
          color: colors.primary.withValues(alpha: 0.7),
        ),
        const SizedBox(width: 8),
        Text(
          'Developed by JStudios',
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 12,
            letterSpacing: 0.2,
          ),
        ),
      ],
    );
  }
}

class _DashboardMetric extends StatelessWidget {
  const _DashboardMetric({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.height,
    required this.oled,
    required this.onTap,
    this.primary = false,
  });

  final String title;
  final String value;
  final IconData icon;
  final double height;
  final bool oled;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    final surface = oled ? Colors.black : colors.surfaceContainerLow;

    final accentedSurface = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.075),
      surface,
    );

    final border = oled
        ? const Color(0xFF30313A)
        : colors.outlineVariant.withValues(alpha: 0.30);

    final radius = BorderRadius.circular(32);

    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          color: oled ? Colors.black : surface,
          gradient: primary && !oled
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [accentedSurface, surface],
                )
              : null,
          borderRadius: radius,
          border: Border.all(color: border, width: oled ? 1 : 0.8),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        height: primary ? 52 : 46,
                        width: primary ? 52 : 46,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(
                            alpha: oled ? 0.15 : 0.12,
                          ),
                          borderRadius: BorderRadius.circular(19),
                        ),
                        child: Icon(
                          icon,
                          size: primary ? 28 : 25,
                          color: colors.primary,
                        ),
                      ),
                      const Spacer(),
                      Icon(
                        Icons.arrow_outward_rounded,
                        size: 19,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.70),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: primary ? 20 : 17,
                          height: 1.15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: primary ? 15 : 14,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    super.key,
    required this.text,
    required this.icon,
    required this.primary,
    required this.onTap,
  });

  final String text;
  final IconData icon;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(100),
    );

    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 59)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 19, vertical: 12),
      ),
      shape: WidgetStatePropertyAll(radius),
      elevation: const WidgetStatePropertyAll(0),
    );

    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 22),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
        ),
      ],
    );

    if (primary) {
      return FilledButton(onPressed: onTap, style: style, child: child);
    }

    return FilledButton.tonal(onPressed: onTap, style: style, child: child);
  }
}
