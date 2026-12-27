import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/design_strings.dart';
import 'package:schul_manager_2/features/settings/color_settings.dart';
import 'package:schul_manager_2/features/settings/navigation_settings.dart';

void main() {
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test('all design messages exist in all seven languages', () {
    for (final language in languages) {
      final strings = DesignStrings(language);
      for (final message in DesignMessage.values) {
        expect(strings(message).trim(), isNotEmpty);
      }
      final capacity = strings.capacity(4, 5);
      expect(capacity, contains('4/5'));
      expect(capacity, isNot(contains('{')));
    }
    expect(
      languages
          .map((l) => DesignStrings(l)(DesignMessage.colorsTitle))
          .toSet()
          .length,
      7,
    );
  });
  for (final language in languages) {
    testWidgets('design and navigation render in $language', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final settings = AppSettingsController(storageScope: 'design-$language');
      await settings.load();
      await settings.setLanguage(language);
      addTearDown(settings.dispose);
      final strings = DesignStrings(language);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  JStudiosV074NavigationSettings(
                    settings: settings,
                    ids: AppSettingsController.navigationModuleIds,
                    labels: AppSettingsController.navigationModuleIds,
                  ),
                  JStudiosV073ColorSettings(settings: settings),
                  Builder(
                    builder: (context) => TextButton(
                      key: const ValueKey('custom-picker'),
                      onPressed: () =>
                          JStudiosV073ColorSettings.showColorPicker(
                            context,
                            current: Colors.blue,
                            language: language,
                          ),
                      child: const Text('Picker'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The settings shell owns the page title. The standalone control owns the hint.
      expect(find.text(strings(DesignMessage.navHint)), findsOneWidget);
      expect(find.text(strings(DesignMessage.colorsTitle)), findsOneWidget);
      expect(find.byKey(const ValueKey('v075-preset-16')), findsOneWidget);
      final picker = find.byKey(const ValueKey('custom-picker'));
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.text(strings(DesignMessage.customColor)), findsOneWidget);
      await tester.tap(find.text(strings(DesignMessage.cancel)).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
