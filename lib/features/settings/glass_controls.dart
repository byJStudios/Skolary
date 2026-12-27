import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';

/// v0.4.4 - glass settings for the existing Appearance category.
/// All seven translations are local so app_strings.dart stays untouched.
class JStudiosV044GlassControls extends StatelessWidget {
  const JStudiosV044GlassControls({super.key, required this.settings});

  final AppSettingsController settings;

  static const _labels = <String, List<String>>{
    'de': [
      'Glaseffekte',
      'Glaseffekt aktivieren',
      'Deckkraft',
      'Unschärfe',
      'Glaseinstellungen zurücksetzen',
    ],
    'en': [
      'Glass effects',
      'Enable glass effect',
      'Opacity',
      'Background blur',
      'Reset glass settings',
    ],
    'lb': [
      'Glaseffekter',
      'Glaseffekt aktivéieren',
      'Deckkraaft',
      'Hannergrond-Onschäerft',
      'Glasastellungen zerécksetzen',
    ],
    'ru': [
      'Эффекты стекла',
      'Включить эффект стекла',
      'Непрозрачность',
      'Размытие фона',
      'Сбросить настройки стекла',
    ],
    'pl': [
      'Efekty szkła',
      'Włącz efekt szkła',
      'Krycie',
      'Rozmycie tła',
      'Zresetuj ustawienia szkła',
    ],
    'tr': [
      'Cam efektleri',
      'Cam efektini etkinleştir',
      'Opaklık',
      'Arka plan bulanıklığı',
      'Cam ayarlarını sıfırla',
    ],
    'uk': [
      'Ефекти скла',
      'Увімкнути ефект скла',
      'Непрозорість',
      'Розмиття фону',
      'Скинути налаштування скла',
    ],
  };

  String label(int index) {
    final words = _labels[settings.effectiveLanguage] ?? _labels['de']!;
    return words[index];
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          key: const ValueKey('v044-glass-enabled'),
          contentPadding: EdgeInsets.zero,
          title: Text(label(1)),
          value: settings.glassEnabled,
          onChanged: (value) {
            settings.setGlassEnabled(value);
          },
        ),
        const SizedBox(height: 9),
        _sliderLabel(
          context,
          label(2),
          '${(settings.glassOpacity * 100).round()} %',
        ),
        Slider(
          key: const ValueKey('v044-glass-opacity'),
          value: settings.glassOpacity,
          min: 0.20,
          max: 1.00,
          divisions: 16,
          label: '${(settings.glassOpacity * 100).round()} %',
          onChanged: settings.glassEnabled
              ? (value) {
                  settings.setGlassOpacity(value);
                }
              : null,
        ),
        const SizedBox(height: 5),
        _sliderLabel(context, label(3), '${settings.glassBlur.round()} px'),
        Slider(
          key: const ValueKey('v044-glass-blur'),
          value: settings.glassBlur,
          min: 0,
          max: 30,
          divisions: 15,
          label: '${settings.glassBlur.round()} px',
          onChanged: settings.glassEnabled
              ? (value) {
                  settings.setGlassBlur(value);
                }
              : null,
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('v044-glass-reset'),
            onPressed: () {
              settings.resetGlass();
            },
            icon: const Icon(Icons.restart_alt_rounded),
            label: Text(label(4)),
          ),
        ),
      ],
    );
  }

  Widget _sliderLabel(BuildContext context, String title, String value) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: colors.primary, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
