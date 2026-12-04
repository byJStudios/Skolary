import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/features/settings/glass_controls.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'v0.4.4: glass settings are persisted and isolated by profile scope',
    () async {
      final first = AppSettingsController(storageScope: 'glass-profile-A');
      await first.load();
      expect(first.glassEnabled, true);
      expect(first.glassOpacity, closeTo(0.35, 0.001));
      expect(first.glassBlur, closeTo(10, 0.001));

      await first.setGlassEnabled(false);
      await first.setGlassOpacity(0.35);
      await first.setGlassBlur(26);

      final reopened = AppSettingsController(storageScope: 'glass-profile-A');
      await reopened.load();
      expect(reopened.glassEnabled, false);
      expect(reopened.glassOpacity, closeTo(0.35, 0.001));
      expect(reopened.glassBlur, closeTo(26, 0.001));

      final other = AppSettingsController(storageScope: 'glass-profile-B');
      await other.load();
      expect(other.glassEnabled, true);
      expect(other.glassOpacity, closeTo(0.35, 0.001));
      expect(other.glassBlur, closeTo(10, 0.001));

      await reopened.resetGlass();
      expect(reopened.glassEnabled, true);
      expect(reopened.glassOpacity, closeTo(0.35, 0.001));
      expect(reopened.glassBlur, closeTo(10, 0.001));

      first.dispose();
      reopened.dispose();
      other.dispose();
    },
  );

  test(
    'web receive preference persists per account without changing defaults',
    () async {
      final first = AppSettingsController(storageScope: 'receive-A');
      await first.load();
      expect(first.privateWebReceiveEnabled, isNull);
      await first.setPrivateWebReceiveEnabled(false);
      final reopened = AppSettingsController(storageScope: 'receive-A');
      final other = AppSettingsController(storageScope: 'receive-B');
      await reopened.load();
      await other.load();
      expect(reopened.privateWebReceiveEnabled, isFalse);
      expect(other.privateWebReceiveEnabled, isNull);
      await reopened.setPrivateWebReceiveEnabled(true);
      await first.load();
      expect(first.privateWebReceiveEnabled, isTrue);
      first.dispose();
      reopened.dispose();
      other.dispose();
    },
  );

  test('v0.4.4: out-of-range values are clamped', () async {
    final settings = AppSettingsController(storageScope: 'glass-clamp');
    await settings.load();
    await settings.setGlassOpacity(-99);
    await settings.setGlassBlur(900);
    expect(settings.glassOpacity, 0.2);
    expect(settings.glassBlur, 30);
    settings.dispose();
  });

  testWidgets('v0.4.4: glass controls render and can be toggled', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettingsController(storageScope: 'glass-widget');
    await settings.load();
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AnimatedBuilder(
              animation: settings,
              builder: (context, child) =>
                  JStudiosV044GlassControls(settings: settings),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('v044-glass-enabled')), findsOneWidget);
    expect(find.byKey(const ValueKey('v044-glass-opacity')), findsOneWidget);
    expect(find.byKey(const ValueKey('v044-glass-blur')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('v044-glass-enabled')));
    await tester.pumpAndSettle();
    expect(settings.glassEnabled, false);

    await tester.tap(find.byKey(const ValueKey('v044-glass-enabled')));
    await tester.pumpAndSettle();
    expect(settings.glassEnabled, true);
  });
}
