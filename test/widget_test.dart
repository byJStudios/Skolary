import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/main.dart';
import 'package:schul_manager_2/core/app_settings.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('Dashboard, Sprachwechsel und Einstellungen funktionieren', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(820, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettingsController();
    addTearDown(settings.dispose);

    await settings.setLanguage('de');

    await tester.pumpWidget(SchulManagerApp(settings: settings));

    await tester.pumpAndSettle();

    expect(find.text('Notendurchschnitt'), findsOneWidget);

    expect(find.byKey(const ValueKey('v041-dashboard-title')), findsOneWidget);

    // Sprache direkt wechseln.
    await settings.setLanguage('en');
    await tester.pumpAndSettle();

    expect(find.text('Grade average'), findsOneWidget);

    // RC7 b43 pins Settings directly in the rail by default.
    final settingsEntry = find.byKey(const ValueKey('v040-nav-5'));
    expect(settingsEntry, findsOneWidget);
    await tester.ensureVisible(settingsEntry);
    await tester.tap(settingsEntry);
    await tester.pumpAndSettle();

    expect(find.text('Appearance'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('settings-appearance')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-theme')));
    await tester.pumpAndSettle();
    expect(find.text('Pure OLED'), findsOneWidget);
  });
}
