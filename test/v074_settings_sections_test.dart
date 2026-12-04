import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/settings/settings_layout.dart';

void main() {
  Future<void> showEightSections(
    WidgetTester tester, {
    required double width,
    required bool legacyScroll,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final layout = JStudiosV042SettingsLayout(
      sections: [for (var i = 0; i < 8; i++) Text('Bereich $i')],
      labels: [for (var i = 0; i < 8; i++) 'Kategorie $i'],
      icons: [for (var i = 0; i < 8; i++) Icons.settings_outlined],
      oled: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: legacyScroll ? SingleChildScrollView(child: layout) : layout,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Acht Kategorien im Smartphone-Layout', (tester) async {
    await showEightSections(tester, width: 390, legacyScroll: false);
    for (var i = 0; i < 8; i++) {
      expect(find.text('Bereich $i'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Achte Kategorie im breiten Legacy-Layout erreichbar', (
    tester,
  ) async {
    await showEightSections(tester, width: 800, legacyScroll: true);
    expect(find.text('Bereich 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v042-category-7')));
    await tester.pumpAndSettle();
    expect(find.text('Bereich 7'), findsOneWidget);
    expect(find.text('Bereich 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Achte Kategorie bei breiter durchgehender Ansicht', (
    tester,
  ) async {
    await showEightSections(tester, width: 900, legacyScroll: false);
    await tester.tap(find.byKey(const ValueKey('v042-category-7')));
    await tester.pumpAndSettle();
    expect(find.text('Bereich 7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
