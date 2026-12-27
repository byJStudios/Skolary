import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/features/dashboard/dashboard.dart';
import 'package:schul_manager_2/features/settings/glass_controls.dart';
import 'package:schul_manager_2/shared/layout/foldable_geometry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('v0.4.5: Fold6 cover, inner and desktop policies', () {
    expect(JStudiosV045Foldable.fromWindowWidth(390), JStudiosViewport.cover);
    expect(JStudiosV045Foldable.fromWindowWidth(770), JStudiosViewport.inner);
    expect(
      JStudiosV045Foldable.fromWindowWidth(1200),
      JStudiosViewport.desktop,
    );
    expect(JStudiosV045Foldable.useBookDashboard(420), false);
    expect(JStudiosV045Foldable.useBookDashboard(600), true);
    expect(JStudiosV045Foldable.useSettingsSplit(390), false);
    expect(JStudiosV045Foldable.useSettingsSplit(740), true);
  });

  test('v0.4.5: fresh and reset preferences use 35%, 10px and 100%', () async {
    final settings = AppSettingsController(storageScope: 'v045-defaults');
    await settings.load();
    expect(settings.glassEnabled, true);
    expect(settings.glassOpacity, closeTo(0.35, 0.001));
    expect(settings.glassBlur, closeTo(10, 0.001));
    expect(settings.uiScale, 1.0);
    await settings.setGlassOpacity(0.65);
    await settings.resetGlass();
    expect(settings.glassOpacity, closeTo(0.35, 0.001));
    settings.dispose();
  });

  testWidgets('v0.4.5: original German umlauts render correctly', (
    tester,
  ) async {
    final settings = AppSettingsController(storageScope: 'v045-utf8');
    await settings.load();
    await settings.setLanguage('de');
    addTearDown(settings.dispose);
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: JStudiosV044GlassControls(settings: settings)),
      ),
    );
    expect(find.text('Unschärfe'), findsOneWidget);
    expect(find.byKey(const ValueKey('v044-glass-blur')), findsOneWidget);
    expect(find.textContaining('Hintergrundunschärfe'), findsNothing);
    expect(find.text('Glaseinstellungen zurücksetzen'), findsOneWidget);
  });

  testWidgets('v0.4.5: dashboard changes to book layout when unfolded', (
    tester,
  ) async {
    final settings = AppSettingsController(storageScope: 'v045-fold');
    await settings.load();
    addTearDown(settings.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosDashboard(
            settings: settings,
            texts: const AppStrings('de'),
            onNavigate: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final grades = find.byKey(const ValueKey('v041-stat-grades'));
    final absences = find.byKey(const ValueKey('v041-stat-attendance'));
    expect(tester.getRect(grades).top, lessThan(tester.getRect(absences).top));

    tester.view.physicalSize = const Size(980, 1000);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(grades).right,
      lessThan(tester.getRect(absences).left),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.5: book cards adapt to narrow width and larger fonts', (
    tester,
  ) async {
    final settings = AppSettingsController(storageScope: 'v045-book-overflow');
    await settings.load();
    addTearDown(settings.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Scaffold(
            body: JStudiosDashboard(
              settings: settings,
              texts: const AppStrings('de'),
              onNavigate: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v041-stat-attendance')), findsOneWidget);
    expect(find.byKey(const ValueKey('v041-stat-sync')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
