import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/glass_theme.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';
import 'package:schul_manager_2/features/settings/color_settings.dart';

void main() {
  double contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return x >= y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
  }

  test('all 17 preset accent foregrounds meet 4.5 to 1', () {
    expect(JStudiosV075ColorPair.presets.length, 17);
    for (final p in JStudiosV075ColorPair.presets) {
      final theme = JStudiosV073GlassTheme(base: p.glass, accent: p.accent);
      expect(
        contrast(theme.onAccent, p.accent),
        greaterThanOrEqualTo(4.5),
        reason: p.name,
      );
    }
  });

  test('opaque custom RGB accents preserve readable foregrounds', () {
    for (var r = 0; r <= 255; r += 17) {
      for (var g = 0; g <= 255; g += 17) {
        for (var b = 0; b <= 255; b += 17) {
          final accent = Color.fromARGB(255, r, g, b);
          final theme = JStudiosV073GlassTheme.defaults.copyWith(
            accent: accent,
          );
          expect(
            contrast(theme.onAccent, accent),
            greaterThanOrEqualTo(4.5),
            reason: '$r,$g,$b',
          );
        }
      }
    }
  });

  test('HEX parser accepts RGB and rejects unsafe/invalid forms', () {
    expect(
      JStudiosV073ColorSettings.parseHex('#2B3C5E'),
      const Color(0xFF2B3C5E),
    );
    expect(
      JStudiosV073ColorSettings.parseHex('364c78'),
      const Color(0xFF364C78),
    );
    expect(JStudiosV073ColorSettings.parseHex('#xyz123'), isNull);
    expect(JStudiosV073ColorSettings.parseHex('12345'), isNull);
  });

  test('OLED black is not derived from glass hue', () {
    final theme = JStudiosV073GlassTheme(
      base: const Color(0xFF364C78),
      accent: const Color(0xFF9DC4FF),
    );
    expect(theme.base, const Color(0xFF364C78));
    expect(theme.glass, isNot(Colors.black));
    expect(theme.accent, const Color(0xFF9DC4FF));
    expect(theme.low, isNot(theme.high));
  });
}
