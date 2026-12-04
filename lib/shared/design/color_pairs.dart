import 'package:material_ui/material_ui.dart';

/// Curated pairs for Pure OLED. Stored per account; other themes use the
/// independent legacy accent selector. No device-specific color logic.
@immutable
class JStudiosV075ColorPair {
  const JStudiosV075ColorPair(
    this.name,
    this.glass,
    this.accent, {
    this.reflectance = .045,
    this.edge = .44,
    this.surface = .61,
  });
  final double reflectance;
  final double edge;
  final double surface;

  final String name;
  final Color glass;
  final Color accent;

  static const presets = <JStudiosV075ColorPair>[
    JStudiosV075ColorPair(
      'Midnight Sapphire',
      Color(0xFF1B212E),
      Color(0xFF4778DF),
    ),
    JStudiosV075ColorPair('Arctic Frost', Color(0xFF182A33), Color(0xFF65BFD6)),
    JStudiosV075ColorPair(
      'Royal Amethyst',
      Color(0xFF252033),
      Color(0xFFA78BFA),
    ),
    JStudiosV075ColorPair(
      'Emerald Night',
      Color(0xFF192B25),
      Color(0xFF68C99A),
    ),
    JStudiosV075ColorPair('Slate Blue', Color(0xFF253342), Color(0xFF91B3D5)),
    // Append only: existing persisted preset indices remain stable.
    JStudiosV075ColorPair(
      'Crystal',
      Color(0xFF344354),
      Color(0xFFB5D9FA),
      reflectance: 0.13,
      edge: 0.62,
      surface: 0.65,
    ),
    JStudiosV075ColorPair(
      'Obsidian',
      Color(0xFF202126),
      Color(0xFFA9AAB6),
      reflectance: 0.018,
      edge: 0.28,
      surface: 0.48,
    ),
    JStudiosV075ColorPair(
      'Aurora',
      Color(0xFF27434A),
      Color(0xFF87D9BD),
      reflectance: 0.11,
      edge: 0.48,
      surface: 0.68,
    ),
    JStudiosV075ColorPair(
      'Frosted',
      Color(0xFF46515C),
      Color(0xFFD8E5F4),
      reflectance: 0.18,
      edge: 0.54,
      surface: 0.79,
    ),
    JStudiosV075ColorPair(
      'Sapphire',
      Color(0xFF142B56),
      Color(0xFF6D9EFF),
      reflectance: 0.07,
      edge: 0.58,
      surface: 0.64,
    ),
    JStudiosV075ColorPair(
      'Liquid Titanium',
      Color(0xFF414449),
      Color(0xFFBAC2CE),
      reflectance: .14,
      edge: .38,
      surface: .75,
    ),
    JStudiosV075ColorPair(
      'Amethyst',
      Color(0xFF3D254D),
      Color(0xFFD7A1E8),
      reflectance: 0.1,
      edge: 0.47,
      surface: 0.62,
    ),
    JStudiosV075ColorPair(
      'Midnight',
      Color(0xFF121D36),
      Color(0xFF789BCF),
      reflectance: 0.025,
      edge: 0.32,
      surface: 0.5,
    ),
    JStudiosV075ColorPair(
      'Emerald',
      Color(0xFF193C30),
      Color(0xFF87D9AF),
      reflectance: 0.08,
      edge: 0.56,
      surface: 0.67,
    ),
    JStudiosV075ColorPair(
      'Amber Silk',
      Color(0xFF443226),
      Color(0xFFE6C19A),
      reflectance: 0.12,
      edge: 0.42,
      surface: 0.71,
    ),
    JStudiosV075ColorPair(
      'Prismatic',
      Color(0xFF353348),
      Color(0xFFC6B5E4),
      reflectance: 0.15,
      edge: 0.66,
      surface: 0.58,
    ),
    JStudiosV075ColorPair(
      'Lunar',
      Color(0xFF353C4A),
      Color(0xFFD5E0F5),
      reflectance: 0.16,
      edge: 0.6,
      surface: 0.69,
    ),
  ];
}
