import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/features/dashboard/dashboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Jeder Test bekommt einen eigenen lokalen
  // Speicher ohne Zugriff auf echte App-Daten.
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<void> renderDashboard(
    WidgetTester tester, {
    required double width,
    ValueChanged<int>? onNavigate,
    Set<String> disabled = const {},
    String language = 'de',
    bool show = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettingsController(storageScope: 'v041-widget-test')
      ..disabledNavigation = disabled
      ..showQuickActions = show;

    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: JStudiosDashboard(
            settings: settings,
            texts: AppStrings(language),
            onNavigate: onNavigate ?? (_) {},
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  testWidgets('Compact Dashboard zeigt Hauptkarte', (tester) async {
    await renderDashboard(tester, width: 390);

    expect(find.byKey(const ValueKey('v041-dashboard-title')), findsOneWidget);

    expect(find.byKey(const ValueKey('v041-stat-grades')), findsOneWidget);

    expect(find.byKey(const ValueKey('v041-dashboard-scroll')), findsOneWidget);
  });

  testWidgets('Noten-Karte navigiert zum Notenbereich', (tester) async {
    int? destination;

    await renderDashboard(
      tester,
      width: 390,
      onNavigate: (index) {
        destination = index;
      },
    );

    await tester.tap(find.byKey(const ValueKey('v041-stat-grades')));

    await tester.pumpAndSettle();

    expect(destination, 1);
  });

  testWidgets('Grosses Layout zeigt alle Statistik-Karten', (tester) async {
    await renderDashboard(tester, width: 1100);

    expect(find.byKey(const ValueKey('v041-stat-grades')), findsOneWidget);

    expect(find.byKey(const ValueKey('v041-stat-attendance')), findsOneWidget);

    expect(find.byKey(const ValueKey('v041-stat-sync')), findsOneWidget);
  });

  testWidgets('shortcuts adapt to width and module settings', (tester) async {
    final excuses = find.byKey(const ValueKey('v041-action-excuses'));
    final attendance = find.byKey(const ValueKey('v041-action-attendance'));
    for (final lang in AppStrings.languageNames.keys) {
      await renderDashboard(tester, width: 390, language: lang);
      await tester.ensureVisible(excuses);
      expect(
        find.descendant(
          of: excuses,
          matching: find.byIcon(Icons.draw_outlined),
        ),
        findsOneWidget,
      );
      expect(find.text(AppStrings(lang)('openExcuses')), findsOneWidget);
      expect(
        tester.getTopLeft(excuses).dy,
        greaterThan(tester.getTopLeft(attendance).dy),
      );
    }
    await renderDashboard(tester, width: 1100);
    expect(tester.getCenter(excuses).dy, tester.getCenter(attendance).dy);
    await renderDashboard(tester, width: 1100, disabled: {'excuses'});
    expect(excuses, findsNothing);
    expect(attendance, findsOneWidget);
    await renderDashboard(
      tester,
      width: 1100,
      disabled: {'excuses', 'grades', 'calendar'},
    );
    expect(find.text('Schnellzugriff'), findsNothing);
    await renderDashboard(tester, width: 1100, show: false);
    expect(excuses, findsNothing);
  });
}
