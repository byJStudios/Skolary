import 'package:material_ui/material_ui.dart';

import 'adaptive_glass.dart';
import 'glass_theme.dart';
import 'prism_surface.dart';

/// Adaptive Glass 2.1. One palette for the OLED route tree, including school
/// modules, calendar controls and large-screen chrome. No database state.
class JStudiosV072Palette {
  const JStudiosV072Palette._();

  static const black = Color(0xFF000000);
  static const low = Color(0xFF0F1728);
  static const glass = Color(0xFF17243C);
  static const high = Color(0xFF223757);
  static const selected = Color(0xFF304D80);
  static const blue = Color(0xFF9DC4FF);
  static const blueBright = Color(0xFFD5E6FF);
  static const outline = Color(0xFF526D9B);
  static const subtleOutline = Color(0xFF334663);
  static const divider = Color(0xFF2D3D55);

  static bool oled(BuildContext context) =>
      Theme.of(context).scaffoldBackgroundColor == black;
}

/// A shared glass surface with theme-aware fallback for light/dark modes.
/// Blur is intentionally reserved for header/navigation surfaces, not used
/// for each timetable cell: that avoids dozens of offscreen layers.
class JStudiosV072GlassPanel extends StatelessWidget {
  const JStudiosV072GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.radius = 22,
    this.selected = false,
    this.blur = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool selected;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final oled = JStudiosV072Palette.oled(context);
    final colors = Theme.of(context).colorScheme;
    final glassTheme = JStudiosV073GlassTheme.of(context);
    final shape = BorderRadius.circular(radius);
    final surface = oled
        ? (selected ? glassTheme.selected : glassTheme.glass)
        : (selected ? colors.primaryContainer : colors.surfaceContainerLow);
    BoxDecoration decorationFor(JStudiosV073GlassTheme tokens) {
      final fill = oled ? (selected ? tokens.selected : tokens.glass) : surface;
      final line = oled
          ? (selected ? tokens.accent : tokens.outline)
          : colors.outlineVariant;
      final highlight = Color.alphaBlend(
        tokens.accent.withValues(alpha: selected ? 0.14 : tokens.reflectance),
        fill,
      );
      return BoxDecoration(
        gradient: oled
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [highlight, fill],
              )
            : null,
        color: oled ? null : fill,
        borderRadius: shape,
        border: Border.all(color: line.withValues(alpha: oled ? 0.72 : 0.54)),
        boxShadow: oled
            ? [
                BoxShadow(
                  color: tokens.accent.withValues(
                    alpha: selected ? 0.13 : 0.045,
                  ),
                  blurRadius: 19,
                  spreadRadius: -9,
                ),
              ]
            : null,
      );
    }

    final content = Padding(padding: padding, child: child);
    final contents = oled
        ? PrismDecoratedBox(
            palette: glassTheme,
            decoration: decorationFor,
            child: content,
          )
        : DecoratedBox(decoration: decorationFor(glassTheme), child: content);
    final highlight = Color.alphaBlend(
      glassTheme.accent.withValues(
        alpha: selected ? 0.14 : glassTheme.reflectance,
      ),
      surface,
    );
    if (!blur || !oled) {
      return contents;
    }
    final variant = JStudiosRenderingExperiment.of(context);
    final sigma = JStudiosGlassPolicy.contentSigma(
      variant,
      glassTheme.blurStrength,
    );
    // The existing opaque gradient hides the filtered backdrop. Preserve its
    // exact colors, clipping, borders and shadows, without the redundant filter.
    final active = JStudiosGlassPolicy.contentEnabled(
      variant,
      glassTheme.blurEnabled,
      sigma,
      opaque: surface.a == 1.0 && highlight.a == 1.0,
    );
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter(
        enabled: active,
        filter: JStudiosBlurFilters.forSigma(active ? sigma : 0),
        child: contents,
      ),
    );
  }
}

/// Consistent, accessible >=44dp glass action; selected state is visible
/// independently from the current app theme. Used by week/date controls.
class JStudiosV072GlassAction extends StatelessWidget {
  const JStudiosV072GlassAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.size = 44,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: SizedBox(
      width: size,
      height: size,
      child: JStudiosV072GlassPanel(
        radius: 14,
        padding: EdgeInsets.zero,
        blur: true,
        selected: selected,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onPressed,
            child: Center(child: Icon(icon, size: 20)),
          ),
        ),
      ),
    ),
  );
}

/// ISO 8601 week-year arithmetic uses UTC calendar dates to avoid DST errors.
class JStudiosV072IsoWeek {
  const JStudiosV072IsoWeek._();

  static (int year, int week) of(DateTime date) {
    final utc = DateTime.utc(date.year, date.month, date.day);
    final thursday = utc.add(Duration(days: 4 - utc.weekday));
    final jan4 = DateTime.utc(thursday.year, 1, 4);
    final firstThursday = jan4.add(Duration(days: 4 - jan4.weekday));
    return (thursday.year, 1 + thursday.difference(firstThursday).inDays ~/ 7);
  }

  static DateTime monday(DateTime date) => DateTime(
    date.year,
    date.month,
    date.day,
  ).subtract(Duration(days: date.weekday - 1));
}

/// Reusable week selector. The date is owned by the existing calendar state;
/// this widget only invokes its callbacks and never writes to SQLite.
class JStudiosV072WeekNavigation extends StatelessWidget {
  const JStudiosV072WeekNavigation({
    super.key,
    required this.day,
    required this.onPrevious,
    required this.onNext,
    required this.onPickDate,
    this.compact = false,
    this.language,
    this.previousLabel = 'Vorige Woche',
    this.nextLabel = 'Nächste Woche',
    this.dateLabel = 'Datum wählen',
  });

  final DateTime day;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onPickDate;
  final bool compact;
  final String? language;
  final String previousLabel;
  final String nextLabel;
  final String dateLabel;

  @override
  Widget build(BuildContext context) {
    final week = JStudiosV072IsoWeek.of(day);
    final colors = Theme.of(context).colorScheme;
    final prefix = switch (language ??
        Localizations.localeOf(context).languageCode) {
      'en' => 'W',
      'lb' => 'Wo.',
      'ru' => 'Нед.',
      'pl' => 'Tydz.',
      'tr' => 'H',
      'uk' => 'Т',
      _ => 'KW',
    };
    final size = compact ? 44.0 : 42.0;
    return Row(
      key: const ValueKey('v072-week-navigation'),
      mainAxisSize: MainAxisSize.min,
      children: [
        JStudiosV072GlassAction(
          key: const ValueKey('v072-week-previous'),
          icon: Icons.chevron_left_rounded,
          tooltip: previousLabel,
          size: size,
          onPressed: onPrevious,
        ),
        const SizedBox(width: 5),
        JStudiosV072GlassPanel(
          radius: 14,
          blur: true,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          selected: true,
          child: Text(
            '$prefix ${week.$2}',
            key: const ValueKey('v072-week-label'),
            maxLines: 1,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: JStudiosV072Palette.oled(context)
                  ? const Color(0xFFE7F0FF)
                  : colors.onPrimaryContainer,
            ),
          ),
        ),
        const SizedBox(width: 5),
        JStudiosV072GlassAction(
          key: const ValueKey('v072-week-next'),
          icon: Icons.chevron_right_rounded,
          tooltip: nextLabel,
          size: size,
          onPressed: onNext,
        ),
        const SizedBox(width: 5),
        JStudiosV072GlassAction(
          key: const ValueKey('v072-week-pick'),
          icon: Icons.calendar_month_outlined,
          tooltip: dateLabel,
          size: size,
          onPressed: onPickDate,
        ),
      ],
    );
  }
}
