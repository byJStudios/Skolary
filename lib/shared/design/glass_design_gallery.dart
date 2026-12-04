import 'package:material_ui/material_ui.dart';

import 'color_pairs.dart';
import 'glass_theme.dart';

/// One gallery for settings and onboarding; persisted catalog order is stable.
class GlassDesignGallery extends StatelessWidget {
  const GlassDesignGallery({
    super.key,
    required this.selected,
    required this.onSelect,
    this.reduceMotion = false,
    this.keyPrefix = 'v075-preset',
  });
  final int selected;
  final ValueChanged<int> onSelect;
  final bool reduceMotion;
  final String keyPrefix;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
      final columns = (width / (132 * textScale.clamp(1.0, 1.5))).floor().clamp(
        1,
        5,
      );
      final tileWidth = (width - (columns - 1) * 10) / columns;
      final duration = reduceMotion || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180);
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (var i = 0; i < JStudiosV075ColorPair.presets.length; i++)
            _PresetTile(
              key: ValueKey('$keyPrefix-$i'),
              pair: JStudiosV075ColorPair.presets[i],
              selected: selected == i,
              width: tileWidth,
              duration: duration,
              onTap: () => onSelect(i),
            ),
        ],
      );
    },
  );
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    super.key,
    required this.pair,
    required this.selected,
    required this.width,
    required this.duration,
    required this.onTap,
  });
  final JStudiosV075ColorPair pair;
  final bool selected;
  final double width;
  final Duration duration;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = JStudiosV073GlassTheme(
      base: pair.glass,
      accent: pair.accent,
      reflectance: pair.reflectance,
      edge: pair.edge,
      surface: pair.surface,
    );
    final radius = BorderRadius.circular(14);
    return Semantics(
      button: true,
      selected: selected,
      label: pair.name,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          width: width,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: radius,
            border: Border.all(
              color: selected ? t.accent : t.outline,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 42,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color.alphaBlend(
                        t.accent.withValues(alpha: t.reflectance),
                        t.glass,
                      ),
                      t.glass,
                    ],
                  ),
                  border: Border.all(color: t.outline),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.dashboard_outlined, size: 16, color: t.accent),
                    const Spacer(),
                    if (selected)
                      Icon(Icons.check_rounded, color: t.accent, size: 17),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Container(
                height: 19,
                decoration: BoxDecoration(
                  color: t.high,
                  border: Border.all(color: t.outline),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final icon in [
                      Icons.dashboard_outlined,
                      Icons.school_outlined,
                      Icons.calendar_today_outlined,
                    ])
                      Icon(icon, color: t.accent, size: 11),
                  ],
                ),
              ),
              const SizedBox(height: 7),
              Text(
                pair.name,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
