import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/features/settings/color_settings.dart';
import 'package:schul_manager_2/features/settings/navigation_settings.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test(
    'new defaults and reset preserve explicit old preferences until reset',
    () async {
      final s = AppSettingsController(storageScope: 'ui-defaults');
      await s.load();
      expect(s.compactMode, isTrue);
      expect(s.glassOpacity, .35);
      expect(s.glassBlur, 10);
      await s.setCompactMode(false);
      await s.setGlassOpacity(.2);
      await s.setGlassBlur(18);
      await s.applyOledPreset(4);
      final reopened = AppSettingsController(storageScope: 'ui-defaults');
      await reopened.load();
      expect(reopened.compactMode, isFalse);
      expect(reopened.glassOpacity, .2);
      expect(reopened.glassBlur, 18);
      expect(reopened.oledPresetIndex, 4);
      await reopened.resetSettings();
      expect(reopened.compactMode, isTrue);
      expect(reopened.glassOpacity, .35);
      expect(reopened.glassBlur, 10);
      s.dispose();
      reopened.dispose();
    },
  );
  testWidgets(
    'all seventeen named material previews select without altering blur',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final s = AppSettingsController(storageScope: 'gallery');
      await s.load();
      await s.setGlassBlur(22);
      addTearDown(s.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AnimatedBuilder(
                animation: s,
                builder: (c, _) => JStudiosV073ColorSettings(settings: s),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < JStudiosV075ColorPair.presets.length; i++) {
        final item = find.byKey(ValueKey('v075-preset-$i'));
        expect(item, findsOneWidget);
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(s.oledPresetIndex, i);
        expect(s.glassBlur, 22);
        expect(s.glassOpacity, .35);
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets('all pins remain stored; overflow status tracks resize', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final s = AppSettingsController(storageScope: 'overflow');
    await s.load();
    await s.setLanguage('de');
    await s.setPinnedNavigation([
      ...AppSettingsController.navigationModuleIds,
      'unknown',
      'overview',
    ]);
    addTearDown(s.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: JStudiosV074NavigationSettings(
              settings: s,
              ids: AppSettingsController.navigationModuleIds,
              labels: AppSettingsController.navigationModuleIds,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(s.pinnedNavigation.length, 8);
    // Settings is the sixth pin and retains its mandatory status in More.
    expect(find.textContaining('5/5 direkt sichtbar'), findsOneWidget);
    expect(find.text('Immer aktiv'), findsNWidgets(2));
    expect(find.text('Unter Mehr (Platzlimit)'), findsNWidgets(2));
    tester.view.physicalSize = const Size(820, 1400);
    await tester.pumpAndSettle();
    expect(find.text('Unter Mehr (Platzlimit)'), findsNothing);
    expect(s.pinnedNavigation.length, 8);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'More frame stays inside safe area and public header omits badge',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      tester.view.viewPadding = const FakeViewPadding(bottom: 34);
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      Widget app(bool developer) => MaterialApp(
        home: JStudiosV040Navigation(
          titles: AppSettingsController.navigationModuleIds,
          icons: List.filled(8, Icons.widgets_outlined),
          selectedIndex: 0,
          onSelect: (_) {},
          content: const SizedBox.expand(),
          onProfileTap: () {},
          profileLabel: 'Profile',
          profileName: 'Fixture',
          moreLabel: 'More',
          showDeveloperBadge: developer,
          pinnedIndices: const [0, 1, 2, 3, 4, 5, 6, 7],
          reduceMotion: true,
        ),
      );
      await tester.pumpWidget(app(false));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v071-version-badge')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('v040-more')));
      await tester.pumpAndSettle();
      final rect = tester.getRect(
        find.byKey(const ValueKey('v082-more-floating-frame')),
      );
      expect(rect.left, greaterThanOrEqualTo(12));
      expect(rect.right, lessThanOrEqualTo(363));
      expect(rect.bottom, lessThanOrEqualTo(778));
      await tester.tapAt(const Offset(20, 100));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(true));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v071-version-badge')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
