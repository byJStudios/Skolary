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
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettingsController(storageScope: 'v041-widget-test');

    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: JStudiosDashboard(
            settings: settings,
            texts: const AppStrings('de'),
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
}
