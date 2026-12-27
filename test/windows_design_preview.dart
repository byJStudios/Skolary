import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/features/settings/glass_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/app/navigation/windows_caption.dart';
import 'package:schul_manager_2/core/legal_acceptance.dart';
import 'package:schul_manager_2/features/onboarding/legal_acceptance_dialog.dart';
import 'package:schul_manager_2/features/settings/flex_settings.dart';
import 'package:schul_manager_2/features/settings/settings_layout.dart';

void main() => _start(glassFixture: false);

// The glass regressions exercise the historical scroll and sidebar geometry.
// Native window validation must mount the same settings tree as the app.
void runGlassFixture() => _start(glassFixture: true);

void _start({required bool glassFixture}) {
  if (!kDebugMode) throw StateError('Debug only');
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  runApp(_Preview(glassFixture: glassFixture));
}

class _Preview extends StatefulWidget {
  const _Preview({required this.glassFixture});
  final bool glassFixture;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  int mode = 1;
  final settings = AppSettingsController(storageScope: 'v111-design-preview');

  @override
  void dispose() {
    settings.dispose();
    super.dispose();
  }

  static const labels = [
    'Updates',
    'Profil',
    'Darstellung',
    'Schule',
    'Datenschutz',
    'Über',
  ];
  LegalDocument sample(LegalDocumentKind kind) => LegalDocument(
    kind: kind,
    version: 'test',
    language: 'de',
    text: List.generate(
      45,
      (i) =>
          'Prüfabschnitt ${i + 1} – Synthetischer Text für die lokale Layoutprüfung.',
    ).join('\n\n'),
  );
  void open(BuildContext context) {
    LegalAcceptanceDialog.open(
      context,
      bundle: LegalDocumentBundle(
        terms: sample(LegalDocumentKind.terms),
        privacy: sample(LegalDocumentKind.privacy),
      ),
      language: 'de',
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: settings,
    builder: (context, _) => MaterialApp(
      builder: windowsCaptionBuilder,
      debugShowCheckedModeBanner: false,
      theme: mode == 0 ? ThemeData.light() : ThemeData.dark(),
      home: Builder(
        builder: (context) => JStudiosV040Navigation(
          titles: const [
            'Übersicht',
            'Noten',
            'Kalender',
            'Zeugnis',
            'Fächer',
            'Einstellungen',
          ],
          icons: const [
            Icons.home,
            Icons.grade,
            Icons.calendar_month,
            Icons.school,
            Icons.book,
            Icons.settings,
          ],
          selectedIndex: 5,
          onSelect: (_) {},
          onProfileTap: () => open(context),
          profileLabel: 'Dialog testen',
          profileName: 'Test',
          moreLabel: 'Mehr',
          oled: mode == 2,
          glassEnabled: settings.glassEnabled,
          glassOpacity: settings.glassOpacity,
          glassBlur: settings.glassBlur,
          content: widget.glassFixture
              ? _glassContent(context)
              : SettingsPanel(settings: settings, texts: AppStrings('de')),
        ),
      ),
    ),
  );

  Widget _glassContent(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: SettingsIntro(
      heading: Wrap(
        spacing: 12,
        children: [
          const Text('Skolary · Lokale Designprüfung'),
          TextButton(
            onPressed: () => setState(() => mode = (mode + 1) % 3),
            child: Text(['Light', 'Dark', 'OLED'][mode]),
          ),
          FilledButton(
            onPressed: () => open(context),
            child: const Text('Rechtsdialog testen'),
          ),
        ],
      ),
      child: JStudiosV042SettingsLayout(
        labels: labels,
        icons: List.filled(labels.length, Icons.settings),
        oled: mode == 2,
        sections: [
          for (final label in labels)
            if (label == 'Darstellung')
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: JStudiosV044GlassControls(settings: settings),
                ),
              )
            else
              Card(
                child: SizedBox(
                  height: 300,
                  child: ListTile(
                    title: Text(label),
                    subtitle: const Text('Testdaten · keine Anmeldung'),
                  ),
                ),
              ),
        ],
      ),
    ),
  );
}
