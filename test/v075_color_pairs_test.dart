import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';
import 'package:schul_manager_2/shared/design/glass_theme.dart';

void main() {
  test('17 distinct OLED pairs include Slate Blue, not Rose Noir', () {
    final pairs = JStudiosV075ColorPair.presets;
    expect(pairs, hasLength(17));
    expect(pairs.map((p) => p.name).toSet(), hasLength(17));
    expect(pairs.any((p) => p.name == 'Slate Blue'), isTrue);
    expect(pairs.any((p) => p.name == 'Rose Noir'), isFalse);
    for (final pair in pairs) {
      expect(pair.glass, isNot(pair.accent));
      final tokens = JStudiosV073GlassTheme(
        base: pair.glass,
        accent: pair.accent,
      );
      expect(tokens.selected, isNot(tokens.glass));
      expect(tokens.outline, isNot(tokens.low));
      expect(pair.glass.computeLuminance(), lessThan(0.18));
      expect(pair.accent.computeLuminance(), greaterThan(0.06));
    }
  });

  test('style extension preserves accent on copyWith', () {
    final pair = JStudiosV075ColorPair.presets.last;
    final tokens = JStudiosV073GlassTheme(
      base: pair.glass,
      accent: pair.accent,
    );
    expect(tokens.copyWith(base: Colors.black).accent, pair.accent);
  });
}
