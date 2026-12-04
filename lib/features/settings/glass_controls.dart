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
      'Transparente Navigation und sichtbare Glasflächen mit Hintergrundunschärfe',
      'Deckkraft',
      'Unschärfe',
      'Glaseinstellungen zurücksetzen',
      'Ein Regler für Bottom-Pill, Seitenleiste und sichtbare Glasflächen.',
    ],
    'en': [
      'Glass effects',
      'Enable glass effect',
      'Translucent navigation and visible glass surfaces with background blur',
      'Opacity',
      'Background blur',
      'Reset glass settings',
      'One control for the bottom pill, sidebar and visible glass surfaces.',
    ],
    'lb': [
      'Glaseffekter',
      'Glaseffekt aktivéieren',
      'Duerchsichteg Navigatioun a siichtbar Glasfläche mat Hannergrond-Onschäerft',
      'Deckkraaft',
      'Hannergrond-Onschäerft',
      'Glasastellungen zerécksetzen',
      'Ee Regler fir d’Navigatiounspëll, d’Säiteleeschte an déi siichtbar Glasflächen.',
    ],
    'ru': [
      'Эффекты стекла',
      'Включить эффект стекла',
      'Полупрозрачная навигация и видимые стеклянные поверхности с размытием фона',
      'Непрозрачность',
      'Размытие фона',
      'Сбросить настройки стекла',
      'Один регулятор для нижней панели, боковой панели и видимых стеклянных поверхностей.',
    ],
    'pl': [
      'Efekty szkła',
      'Włącz efekt szkła',
      'Przezroczysta nawigacja i widoczne powierzchnie szklane z rozmytym tłem',
      'Krycie',
      'Rozmycie tła',
      'Zresetuj ustawienia szkła',
      'Jeden suwak dla dolnego paska, panelu bocznego i widocznych powierzchni szklanych.',
    ],
    'tr': [
      'Cam efektleri',
      'Cam efektini etkinleştir',
      'Arka plan bulanıklığına sahip saydam gezinme ve görünür cam yüzeyler',
      'Opaklık',
      'Arka plan bulanıklığı',
      'Cam ayarlarını sıfırla',
      'Alt gezinme çubuğu, yan panel ve görünür cam yüzeyler için tek ayar.',
    ],
    'uk': [
      'Ефекти скла',
      'Увімкнути ефект скла',
      'Напівпрозора навігація та видимі скляні поверхні з розмиттям фону',
      'Непрозорість',
      'Розмиття фону',
      'Скинути налаштування скла',
      'Один регулятор для нижньої панелі, бічної панелі та видимих скляних поверхонь.',
    ],
  };

  String _label(int index) {
    final words = _labels[settings.effectiveLanguage] ?? _labels['de']!;
    return words[index];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _label(0),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile.adaptive(
          key: const ValueKey('v044-glass-enabled'),
          contentPadding: EdgeInsets.zero,
          title: Text(_label(1)),
          subtitle: Text(_label(2)),
          value: settings.glassEnabled,
          onChanged: (value) {
            settings.setGlassEnabled(value);
          },
        ),
        const SizedBox(height: 9),
        _sliderLabel(
          context,
          _label(3),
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
        _sliderLabel(context, _label(4), '${settings.glassBlur.round()} px'),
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
        const SizedBox(height: 9),
        Text(
          _label(6),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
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
            label: Text(_label(5)),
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
