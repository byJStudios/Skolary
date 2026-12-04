import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/design_strings.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/design/color_pairs.dart';
import '../../shared/design/glass_design_gallery.dart';
import '../../shared/design/prism_sweep.dart';

/// Owns the dialog controller inside its route. Avoid disposing an actively
/// animating bottom sheet/dialog dependency in the caller's `finally` block.
class JStudiosV073ColorSettings extends StatelessWidget {
  const JStudiosV073ColorSettings({super.key, required this.settings});
  final AppSettingsController settings;

  static String hex(Color color) =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  static Color? parseHex(String raw) {
    final value = raw.trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)) {
      return null;
    }
    return Color(0xFF000000 | int.parse(value, radix: 16));
  }

  static Future<Color?> showColorPicker(
    BuildContext context, {
    required Color current,
    String? language,
  }) => showDialog<Color>(
    context: context,
    builder: (_) => _ColorPickerDialog(
      current: current,
      accent: true,
      custom: true,
      language: language ?? Localizations.localeOf(context).languageCode,
    ),
  );

  Future<void> _pick(BuildContext context, {required bool accent}) async {
    final result = await showDialog<Color>(
      context: context,
      builder: (_) => _ColorPickerDialog(
        current: accent ? settings.oledAccentColor : settings.oledGlassColor,
        accent: accent,
        language: settings.effectiveLanguage,
      ),
    );
    if (result == null) {
      return;
    }
    if (accent) {
      await settings.setOledAccentColor(result);
    } else {
      await settings.setOledGlassColor(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = DesignStrings(settings.effectiveLanguage);
    final preset = settings.oledPresetIndex < 0
        ? JStudiosV075ColorPair.presets.first
        : JStudiosV075ColorPair.presets[settings.oledPresetIndex];
    final tokens = JStudiosV073GlassTheme(
      base: settings.oledGlassColor,
      accent: settings.oledAccentColor,
      reflectance: preset.reflectance,
      edge: preset.edge,
      surface: preset.surface,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t(DesignMessage.colorsTitle),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(t(DesignMessage.colorsHint)),
        const SizedBox(height: 12),
        Text(
          t(DesignMessage.designs),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        GlassDesignGallery(
          selected: settings.oledPresetIndex,
          reduceMotion: settings.reduceMotion,
          onSelect: settings.applyOledPreset,
        ),

        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            OutlinedButton.icon(
              onPressed: () => _pick(context, accent: false),
              icon: CircleAvatar(backgroundColor: tokens.base, radius: 13),
              label: Text('${t(DesignMessage.glass)} ${hex(tokens.base)}'),
            ),
            OutlinedButton.icon(
              onPressed: () => _pick(context, accent: true),
              icon: CircleAvatar(backgroundColor: tokens.accent, radius: 13),
              label: Text('${t(DesignMessage.accent)} ${hex(tokens.accent)}'),
            ),
            TextButton.icon(
              onPressed: settings.resetOledColors,
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(t(DesignMessage.defaultColors)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        PrismDesignPreview(
          palette: tokens,
          name: settings.oledPresetIndex < 0
              ? t(DesignMessage.preview)
              : preset.name,
          language: settings.effectiveLanguage,
          reduceMotion: settings.reduceMotion,
        ),
      ],
    );
  }
}

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.current,
    required this.accent,
    required this.language,
    this.custom = false,
  });
  final String language;
  final bool custom;
  final Color current;
  final bool accent;
  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late Color _color;
  late HSVColor _hsv;
  late final TextEditingController _controller;
  static const shades = <Color>[
    Color(0xFF1B212E),
    Color(0xFF2D3443),
    Color(0xFF2B3C5E),
    Color(0xFF364C78),
    Color(0xFF284D80),
    Color(0xFF36567B),
    Color(0xFF206E6B),
    Color(0xFF58416F),
    Color(0xFF7B4152),
  ];
  static const accents = <Color>[
    Color(0xFF9DC4FF),
    Color(0xFF7DA8FF),
    Color(0xFF6DDAE9),
    Color(0xFF62D4BC),
    Color(0xFFFFB085),
    Color(0xFFF28EB0),
    Color(0xFFD4ABFF),
    Color(0xFFFFD878),
    Color(0xFF006D3B),
    Color(0xFF168B4C),
    Color(0xFFBB2438),
    Color(0xFFE23636),
    Color(0xFF1B57C2),
    Color(0xFF4623A0),
    Color(0xFFEF8E00),
    Color(0xFFCCA800),
    Color(0xFF089C9C),
  ];
  @override
  void initState() {
    super.initState();
    _color = widget.current;
    _hsv = HSVColor.fromColor(_color);
    _controller = TextEditingController(
      text: JStudiosV073ColorSettings.hex(_color),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _choose(Color color) => setState(() {
    _color = color;
    _hsv = HSVColor.fromColor(color);
    _controller.text = JStudiosV073ColorSettings.hex(color);
  });

  @override
  Widget build(BuildContext context) {
    final t = DesignStrings(widget.language);
    return AlertDialog(
      title: Text(
        t(
          widget.custom
              ? DesignMessage.customColor
              : widget.accent
              ? DesignMessage.accentTitle
              : DesignMessage.glassTitle,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              decoration: BoxDecoration(
                color: _color,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white38),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              decoration: InputDecoration(labelText: t(DesignMessage.hex)),
              onChanged: (value) {
                final parsed = JStudiosV073ColorSettings.parseHex(value);
                if (parsed == null) {
                  return;
                }
                setState(() {
                  _color = parsed;
                  _hsv = HSVColor.fromColor(parsed);
                });
              },
            ),
            const SizedBox(height: 12),
            Text('${t(DesignMessage.hue)} · ${_hsv.hue.round()}°'),
            Slider(
              value: _hsv.hue,
              max: 360,
              onChanged: (v) => _choose(_hsv.withHue(v).toColor()),
            ),
            Text(t(DesignMessage.saturation)),
            Slider(
              value: _hsv.saturation,
              onChanged: (v) => _choose(_hsv.withSaturation(v).toColor()),
            ),
            Text(t(DesignMessage.brightness)),
            Slider(
              value: _hsv.value,
              onChanged: (v) => _choose(_hsv.withValue(v).toColor()),
            ),
            Text(t(DesignMessage.palette)),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final color in widget.accent ? accents : shades)
                  Tooltip(
                    message: JStudiosV073ColorSettings.hex(color),
                    child: InkWell(
                      onTap: () => _choose(color),
                      child: CircleAvatar(
                        radius: 19,
                        backgroundColor: color,
                        child: _color == color
                            ? const Icon(Icons.check, color: Colors.white)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t(DesignMessage.cancel)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color),
          child: Text(t(DesignMessage.apply)),
        ),
      ],
    );
  }
}
