import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../layout/foldable_geometry.dart';
import 'glass_theme.dart';
import 'prism_surface.dart';

/// Viewport rules. No hard-coded device model checks: DeX, split screen, and
/// resizable tablet windows are classified by their actual logical width.
enum JStudiosV065WindowClass { compact, expanded, large }

class JStudiosV065AdaptivePolicy {
  const JStudiosV065AdaptivePolicy._();

  static JStudiosV065WindowClass classify(double logicalWidth) {
    if (logicalWidth < JStudiosV045Foldable.innerWindowMinWidth) {
      return JStudiosV065WindowClass.compact;
    }
    if (logicalWidth < JStudiosV045Foldable.desktopWindowMinWidth) {
      return JStudiosV065WindowClass.expanded;
    }
    return JStudiosV065WindowClass.large;
  }

  static bool useSideDock(double logicalWidth) =>
      classify(logicalWidth) != JStudiosV065WindowClass.compact;
}

/// Scoped controls for isolated rendering experiments. Default is normal production.
enum JStudiosRenderingVariant {
  reference,
  navigationOnly,
  optimizedGlass,
  balancedGlass,
  blurOff,
}

/// Only the explicitly scoped diagnostic control may override navigation blur.
/// Production skips invisible filters, not translucent navigation surfaces.
class JStudiosGlassPolicy {
  const JStudiosGlassPolicy._();

  static bool navigationEnabled(
    JStudiosRenderingVariant variant,
    bool enabled,
    double sigma,
  ) => enabled && sigma > 0 && variant != JStudiosRenderingVariant.blurOff;

  static bool contentEnabled(
    JStudiosRenderingVariant variant,
    bool enabled,
    double sigma, {
    required bool opaque,
  }) =>
      enabled &&
      sigma > 0 &&
      variant != JStudiosRenderingVariant.blurOff &&
      variant != JStudiosRenderingVariant.navigationOnly &&
      !(variant == JStudiosRenderingVariant.optimizedGlass && opaque);

  static double contentSigma(
    JStudiosRenderingVariant variant,
    double strength,
  ) {
    final sigma = strength.clamp(0.0, 30.0).toDouble() * 13 / 18;
    return variant == JStudiosRenderingVariant.balancedGlass
        ? sigma * 0.65
        : sigma;
  }
}

class JStudiosRenderingExperiment extends InheritedWidget {
  const JStudiosRenderingExperiment({
    super.key,
    required this.variant,
    required super.child,
  });
  final JStudiosRenderingVariant variant;

  static JStudiosRenderingVariant of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<JStudiosRenderingExperiment>()
          ?.variant ??
      JStudiosRenderingVariant.optimizedGlass;

  @override
  bool updateShouldNotify(JStudiosRenderingExperiment oldWidget) =>
      variant != oldWidget.variant;
}

/// Reuse immutable blur filters without unbounded retention of slider values.
class JStudiosBlurFilters {
  JStudiosBlurFilters._();
  static final Map<double, ImageFilter> _filters = <double, ImageFilter>{};
  static ImageFilter forSigma(double sigma) {
    final existing = _filters[sigma];
    if (existing != null) {
      return existing;
    }
    if (_filters.length >= 16) {
      _filters.remove(_filters.keys.first);
    }
    return _filters[sigma] = ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
  }
}

/// Shared style for floating interactive surfaces. The existing horizontal
/// cover-screen dock remains the reference for blur, radius and opacity.
class JStudiosV065GlassSurface extends StatelessWidget {
  const JStudiosV065GlassSurface({
    super.key,
    required this.child,
    this.enabled = true,
    this.opacity = 0.20,
    this.blur = 18.0,
    this.oled = false,
    this.radius = 44,
  });

  final Widget child;
  final bool enabled;
  final double opacity;
  final double blur;
  final bool oled;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = JStudiosV073GlassTheme.of(context);
    final safeOpacity = opacity.clamp(0.20, 1.0).toDouble();
    final safeBlur = blur.clamp(0.0, 30.0).toDouble();
    final shape = BorderRadius.circular(radius);
    BoxDecoration decorationFor(JStudiosV073GlassTheme tokens) {
      final backdrop = oled ? tokens.glass : colors.surfaceContainerHigh;
      final border = oled
          ? tokens.outline
          : colors.outlineVariant.withValues(alpha: 0.63);
      return BoxDecoration(
        color: backdrop.withValues(
          alpha: enabled
              ? (oled
                    ? (safeOpacity + 0.40).clamp(0.52, 0.92).toDouble()
                    : safeOpacity)
              : 1,
        ),
        borderRadius: shape,
        border: Border.all(
          color: border.withValues(alpha: oled ? 0.72 : 1),
          width: 1,
        ),
        boxShadow: oled
            ? [
                BoxShadow(
                  color: tokens.accent.withValues(alpha: 0.09),
                  blurRadius: 22,
                  spreadRadius: -8,
                ),
              ]
            : null,
      );
    }

    final blurActive = JStudiosGlassPolicy.navigationEnabled(
      JStudiosRenderingExperiment.of(context),
      enabled,
      safeBlur,
    );
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter(
        enabled: blurActive,
        filter: JStudiosBlurFilters.forSigma(blurActive ? safeBlur : 0),
        child: oled
            ? PrismDecoratedBox(
                palette: palette,
                decoration: decorationFor,
                child: child,
              )
            : DecoratedBox(decoration: decorationFor(palette), child: child),
      ),
    );
  }
}

/// Presentation-only wrapper around the existing NavigationRail. It NEVER
/// recreates its destinations, profile actions or navigation callbacks.
/// A small collapse handle can tuck the dock away while maximizing workspace.
class JStudiosV065FloatingRail extends StatefulWidget {
  const JStudiosV065FloatingRail({
    super.key,
    required this.child,
    this.glassEnabled = true,
    this.glassOpacity = 0.20,
    this.glassBlur = 18,
    this.oled = false,
    this.reduceMotion = false,
    this.collapseForCalendar = false,
    this.onCollapsedChanged,
    this.collapsed,
    this.language,
  });

  final Widget child;
  final bool glassEnabled;
  final double glassOpacity;
  final double glassBlur;
  final bool oled;
  final bool reduceMotion;
  final bool collapseForCalendar;
  final ValueChanged<bool>? onCollapsedChanged;

  /// When supplied, the parent owns the entire collapse state.
  final bool? collapsed;
  final String? language;

  @override
  State<JStudiosV065FloatingRail> createState() =>
      _JStudiosV065FloatingRailState();
}

class _JStudiosV065FloatingRailState extends State<JStudiosV065FloatingRail> {
  bool _collapsed = false;
  bool _previousManualState = false;

  @override
  void initState() {
    super.initState();
    _collapsed = widget.collapseForCalendar;
  }

  @override
  void didUpdateWidget(covariant JStudiosV065FloatingRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapseForCalendar != widget.collapseForCalendar) {
      if (widget.collapseForCalendar) {
        _previousManualState = _collapsed;
        _collapsed = true;
      } else {
        _collapsed = _previousManualState;
      }
    }
  }

  String _navigationTooltip(BuildContext context, {required bool expand}) {
    final language =
        widget.language ?? Localizations.localeOf(context).languageCode;
    return switch (language) {
      'en' => expand ? 'Expand navigation' : 'Collapse navigation',
      'lb' => expand ? 'Navigatioun opklappen' : 'Navigatioun zesummeklappen',
      'ru' => expand ? 'Развернуть навигацию' : 'Свернуть навигацию',
      'pl' => expand ? 'Rozwiń nawigację' : 'Zwiń nawigację',
      'tr' => expand ? 'Gezinmeyi genişlet' : 'Gezinmeyi daralt',
      'uk' => expand ? 'Розгорнути навігацію' : 'Згорнути навігацію',
      _ => expand ? 'Navigation öffnen' : 'Navigation einklappen',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final effectiveCollapsed = widget.collapsed ?? _collapsed;
    final reduceMotion =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 240);

    // Rail keeps its original semantics and destinations. The background
    // comes entirely from our floating glass surface.
    final child = NavigationRailTheme(
      data: theme.navigationRailTheme.copyWith(
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      child: widget.child,
    );

    // The dock must never overlap Android's gesture strip. SafeArea removes
    // the actual system inset; the extra 20dp keeps the pill visibly floating.
    return SafeArea(
      top: false,
      right: false,
      bottom: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 20),
        child: Align(
          // In the calendar a centered handle obscures the clock axis.
          // Place it in the header zone while retaining the floating glass.
          // Keep the handle anchored to the same top-left origin in both
          // animation states. Previously it jumped from center to top.
          alignment: Alignment.topLeft,
          child: AnimatedSwitcher(
            key: const ValueKey('v065-floating-rail'),
            duration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.topLeft,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: (transitionChild, animation) =>
                FadeTransition(opacity: animation, child: transitionChild),
            child: JStudiosV065GlassSurface(
              key: ValueKey(effectiveCollapsed ? 'v065-closed' : 'v065-open'),
              enabled: widget.glassEnabled,
              opacity: widget.glassOpacity,
              blur: widget.glassBlur,
              oled: widget.oled,
              radius: 44,
              child: effectiveCollapsed
                  ? IconButton(
                      key: const ValueKey('v065-rail-expand'),
                      tooltip: _navigationTooltip(context, expand: true),
                      onPressed: () {
                        if (widget.collapsed == null) {
                          setState(() => _collapsed = false);
                        }
                        widget.onCollapsedChanged?.call(false);
                      },
                      icon: const Icon(Icons.chevron_right_rounded),
                      constraints: const BoxConstraints(
                        minWidth: 52,
                        minHeight: 64,
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: 40,
                          child: IconButton(
                            key: const ValueKey('v065-rail-collapse'),
                            tooltip: _navigationTooltip(context, expand: false),
                            color: colors.onSurfaceVariant,
                            onPressed: () {
                              if (widget.collapsed == null) {
                                setState(() => _collapsed = true);
                              }
                              widget.onCollapsedChanged?.call(true);
                            },
                            icon: const Icon(Icons.chevron_left_rounded),
                            iconSize: 20,
                          ),
                        ),
                        Flexible(child: child),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Three deliberate glass presets, reusing the established per-user settings.
/// The existing fine-grained opacity and blur sliders remain available.
class JStudiosV065GlassPresets extends StatelessWidget {
  const JStudiosV065GlassPresets({super.key, required this.settings});

  final AppSettingsController settings;

  Future<void> _apply(double opacity, double blur) async {
    await settings.setGlassEnabled(true);
    await settings.setGlassOpacity(opacity);
    await settings.setGlassBlur(blur);
  }

  static (String, String, String, String) labels(String language) =>
      switch (language) {
        'en' => ('Glass presets', 'Subtle', 'Standard', 'Strong'),
        'lb' => ('Glas-Virastellungen', 'Diskret', 'Standard', 'Staark'),
        'ru' => ('Предустановки стекла', 'Лёгкий', 'Стандартный', 'Сильный'),
        'pl' => ('Ustawienia wstępne szkła', 'Subtelny', 'Standard', 'Mocny'),
        'tr' => ('Cam ön ayarları', 'Hafif', 'Standart', 'Yoğun'),
        'uk' => ('Скляні ефекти', 'Легкий', 'Стандарт', 'Сильний'),
        _ => ('Glas-Voreinstellungen', 'Dezent', 'Standard', 'Stark'),
      };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final translated = labels(settings.effectiveLanguage);
    final presets = <(String, double, double)>[
      (translated.$2, 0.35, 10),
      (translated.$3, 0.20, 18),
      (translated.$4, 0.20, 28),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(translated.$1, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var index = 0; index < presets.length; index++)
                ChoiceChip(
                  key: ValueKey('v065-glass-preset-$index'),
                  avatar: Icon(Icons.blur_on_rounded, color: colors.primary),
                  label: Text(presets[index].$1),
                  selected:
                      settings.glassEnabled &&
                      (settings.glassOpacity - presets[index].$2).abs() <
                          .001 &&
                      (settings.glassBlur - presets[index].$3).abs() < .001,
                  onSelected: (_) =>
                      _apply(presets[index].$2, presets[index].$3),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
