import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/core/app_settings.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  for (final width in [390.0, 820.0]) {
    testWidgets('Android back follows module history at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = AppSettingsController();
      addTearDown(settings.dispose);
      await settings.setReduceMotion(true);
      await tester.pumpWidget(SchulManagerApp(settings: settings));
      await tester.pumpAndSettle();
      JStudiosV040Navigation nav() => tester.widget<JStudiosV040Navigation>(
        find.byType(JStudiosV040Navigation),
      );
      expect(nav().selectedIndex, 0);
      nav().onSelect(1);
      await tester.pumpAndSettle();
      nav().onSelect(5);
      await tester.pumpAndSettle();
      expect(nav().selectedIndex, 5);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(nav().selectedIndex, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(nav().selectedIndex, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(nav().selectedIndex, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('disabled history modules are skipped and dialogs close first', (
    tester,
  ) async {
    final settings = AppSettingsController();
    addTearDown(settings.dispose);
    await settings.setReduceMotion(true);
    await tester.pumpWidget(SchulManagerApp(settings: settings));
    await tester.pumpAndSettle();
    JStudiosV040Navigation nav() => tester.widget<JStudiosV040Navigation>(
      find.byType(JStudiosV040Navigation),
    );
    nav().onSelect(1);
    await tester.pumpAndSettle();
    nav().onSelect(5);
    await tester.pumpAndSettle();
    await settings.setNavigationEnabled('grades', false);
    await tester.pumpAndSettle();
    showDialog<void>(
      context: tester.element(find.byType(JStudiosV040Navigation)),
      builder: (_) => const AlertDialog(title: Text('Fixture dialog')),
    );
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Fixture dialog'), findsNothing);
    expect(nav().selectedIndex, 5);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(nav().selectedIndex, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('OLED appearance choice borders track the active palette', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = AppSettingsController();
    addTearDown(settings.dispose);
    await settings.setTheme(AppThemeMode.oled);
    await settings.applyOledPreset(16);
    await settings.setReduceMotion(true);
    await tester.pumpWidget(SchulManagerApp(settings: settings));
    await tester.pumpAndSettle();
    tester
        .widget<JStudiosV040Navigation>(find.byType(JStudiosV040Navigation))
        .onSelect(5);
    await tester.pumpAndSettle();
    final expected = SchulManagerApp(settings: settings)
        .buildDiagnosticsOledTheme()
        .colorScheme;
    final chips = <ChoiceChip>[];
    Future<void> go(String id) async {
      final row = find.byKey(ValueKey('settings-$id'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    await go('appearance');
    for (final id in ['theme', 'layout']) {
      await go(id);
      chips.addAll(
        tester
            .widgetList<ChoiceChip>(find.byType(ChoiceChip))
            .where((c) => c.side != null),
      );
      await go('back');
    }
    expect(chips.length, greaterThan(8));
    for (final chip in chips) {
      expect(
        chip.side!.color,
        chip.selected ? expected.primary : expected.outline,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
