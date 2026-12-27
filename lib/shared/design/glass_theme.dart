import 'package:material_ui/material_ui.dart';

/// Profile-scoped OLED glass design tokens. One source of truth for panels,
/// cards, dialogs and controls, including the floating bottom pill.
@immutable
class JStudiosV073GlassTheme extends ThemeExtension<JStudiosV073GlassTheme> {
  const JStudiosV073GlassTheme({
    required this.base,
    required this.accent,
    this.blurStrength = 18.0,
    this.blurEnabled = true,
    this.reflectance = .045,
    this.edge = .44,
    this.surface = .61,
  });

  static const defaults = JStudiosV073GlassTheme(
    base: Color(0xFF1B212E),
    accent: Color(0xFF4778DF),
  );

  final Color base;
  final Color accent;
  final double blurStrength;
  final bool blurEnabled;
  final double reflectance, edge, surface;

  /// Illustration ink stays independent of backdrop opacity and blur.
  static Color illustration(BuildContext context) => Color.lerp(
    of(context).base,
    Theme.of(context).colorScheme.onSurface,
    .55,
  )!;

  Color get low => Color.lerp(Colors.black, base, 0.35)!;
  Color get glass => Color.lerp(Colors.black, base, surface)!;
  Color get high => Color.lerp(Colors.black, base, 0.82)!;
  Color get selected => Color.lerp(base, accent, 0.24)!;
  Color get outline => Color.lerp(base, accent, edge)!;
  Color get subtleOutline => Color.lerp(base, accent, 0.20)!;

  /// Keep the established foreground colors whenever they are readable.
  /// Pure black is the fallback where neither reaches 4.5:1 on the
  /// opaque accent. Preset colors and persisted indices remain unchanged.
  Color get onAccent {
    const dark = Color(0xFF101927);
    final luminance = accent.computeLuminance();
    final whiteRatio = 1.05 / (luminance + .05);
    final darkLuminance = dark.computeLuminance();
    final darkRatio = (luminance >= darkLuminance
        ? (luminance + .05) / (darkLuminance + .05)
        : (darkLuminance + .05) / (luminance + .05));
    if (whiteRatio >= 4.5 && whiteRatio >= darkRatio) return Colors.white;
    if (darkRatio >= 4.5) return dark;
    if (whiteRatio >= 4.5) return Colors.white;
    return Colors.black;
  }

  static JStudiosV073GlassTheme of(BuildContext context) =>
      Theme.of(context).extension<JStudiosV073GlassTheme>() ?? defaults;

  @override
  JStudiosV073GlassTheme copyWith({
    Color? base,
    Color? accent,
    double? blurStrength,
    bool? blurEnabled,
    double? reflectance,
    double? edge,
    double? surface,
  }) => JStudiosV073GlassTheme(
    base: base ?? this.base,
    accent: accent ?? this.accent,
    blurStrength: blurStrength ?? this.blurStrength,
    blurEnabled: blurEnabled ?? this.blurEnabled,
    reflectance: reflectance ?? this.reflectance,
    edge: edge ?? this.edge,
    surface: surface ?? this.surface,
  );

  @override
  JStudiosV073GlassTheme lerp(
    covariant ThemeExtension<JStudiosV073GlassTheme>? other,
    double t,
  ) {
    if (other is! JStudiosV073GlassTheme) {
      return this;
    }
    return JStudiosV073GlassTheme(
      base: Color.lerp(base, other.base, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      blurStrength: blurStrength + (other.blurStrength - blurStrength) * t,
      blurEnabled: t < 0.5 ? blurEnabled : other.blurEnabled,
      reflectance: reflectance + (other.reflectance - reflectance) * t,
      edge: edge + (other.edge - edge) * t,
      surface: surface + (other.surface - surface) * t,
    );
  }
}
