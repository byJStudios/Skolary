import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/oobe_strings.dart';
import 'package:schul_manager_2/features/onboarding/oobe_guide.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';
import 'package:schul_manager_2/shared/design/prism_sweep.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  test('complete localized guide and design catalog', () {
    expect(JStudiosV075ColorPair.presets.length, 17);
    for (final l in languages) {
      final s = OobeStrings(l);
      for (final key in OobeMessage.values) {
        expect(s(key).trim(), isNotEmpty);
        expect(s(key), isNot(contains('\uFFFD')));
      }
      expect(s.step(1, 3), contains('1'));
      expect(s.step(1, 3), contains('3'));
      expect(s.step(1, 3), isNot(contains('{')));
    }
  });
  for (final l in languages) {
    testWidgets('guide preview and back/finish stay local in $l', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final t = OobeStrings(l);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => OobeGuide.open(
                  context,
                  language: l,
                  initialPreset: 4,
                  reduceMotion: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(t(OobeMessage.welcome)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('oobe-next')));
      await tester.pumpAndSettle();
      expect(find.text(t(OobeMessage.appearance)), findsOneWidget);
      expect(find.text('Slate Blue'), findsWidgets);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('oobe-fullscreen')), findsOneWidget);
      final lunar = find.byKey(const ValueKey('oobe-preset-16'));
      await tester.ensureVisible(lunar);
      await tester.tap(lunar);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PrismDesignPreview>(
              find.byKey(const ValueKey('oobe-preview')),
            )
            .name,
        'Lunar',
      );
      expect(
        tester
            .widget<PrismDesignPreview>(
              find.byKey(const ValueKey('oobe-preview')),
            )
            .reduceMotion,
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('oobe-next')));
      await tester.pumpAndSettle();
      expect(find.text(t(OobeMessage.dataBody)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('oobe-back')));
      await tester.pumpAndSettle();
      expect(find.text('Lunar'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('oobe-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oobe-next')));
      await tester.pumpAndSettle();
      expect(find.text(t(OobeMessage.ready)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('oobe-next')));
      await tester.pumpAndSettle();
      expect(find.byType(OobeGuide), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(320, 720),
    const Size(375, 812),
    const Size(420, 900),
    const Size(800, 900),
    const Size(1280, 800),
    const Size(1440, 900),
  ]) {
    testWidgets('appearance preview stays visible at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: const OobeGuide(language: 'ru', setupMode: true),
        ),
      );
      await tester.pumpAndSettle();
      final preview = find.byKey(const ValueKey('oobe-preview'));
      final scroll = find.byKey(const ValueKey('oobe-body-scroll'));
      final bounds = tester.getRect(preview);
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.bottom, lessThanOrEqualTo(size.height));
      expect(tester.takeException(), isNull);
      final lunar = find.byKey(const ValueKey('oobe-preset-16'));
      await Scrollable.ensureVisible(tester.element(lunar), alignment: .5);
      await tester.pumpAndSettle();
      expect(tester.getRect(preview), bounds);
      expect(tester.getRect(scroll).height, greaterThanOrEqualTo(64));
      expect(tester.getRect(scroll).contains(tester.getCenter(lunar)), isTrue);
      await tester.tap(lunar);
      await tester.pumpAndSettle();
      expect(tester.widget<PrismDesignPreview>(preview).name, 'Lunar');
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('settings guide is optional and cannot change preferences', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = AppSettingsController(storageScope: 'oobe-test');
    addTearDown(settings.dispose);
    await settings.load();
    await settings.setLanguage('en');
    await settings.setCompactMode(false);
    await settings.applyOledPreset(4);
    await settings.setGlassBlur(22);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPanel(
            settings: settings,
            texts: const AppStrings('en'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(OobeGuide), findsNothing);
    await tester.tap(find.byKey(const ValueKey('v042-category-7')));
    await tester.pumpAndSettle();
    final entry = find.byKey(const ValueKey('oobe-open-guide'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(OobeGuide), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oobe-close')));
    await tester.pumpAndSettle();
    expect(find.byType(OobeGuide), findsNothing);
    final reopened = AppSettingsController(storageScope: 'oobe-test');
    await reopened.load();
    addTearDown(reopened.dispose);
    expect(reopened.language, 'en');
    expect(reopened.compactMode, isFalse);
    expect(reopened.oledPresetIndex, 4);
    expect(reopened.glassBlur, 22);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
