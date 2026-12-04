import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/settings/settings_layout.dart';

void main() {
  Future<void> showLayout(WidgetTester tester, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: JStudiosV042SettingsLayout(
              sections: [for (var i = 0; i < 7; i++) Text('Inhalt Gruppe $i')],
              labels: const [
                'Profil',
                'Darstellung',
                'Dashboard',
                'Schule',
                'OneDrive',
                'Datenschutz',
                'Info',
              ],
              icons: const [
                Icons.person,
                Icons.palette,
                Icons.dashboard,
                Icons.school,
                Icons.cloud,
                Icons.shield,
                Icons.info,
              ],
              oled: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Compact: alle Einstellungsgruppen vorhanden', (tester) async {
    await showLayout(tester, 390);
    for (var i = 0; i < 7; i++) {
      expect(find.text('Inhalt Gruppe $i'), findsOneWidget);
    }
  });

  testWidgets('Fold innen: Kategorien wechseln den Inhalt', (tester) async {
    await showLayout(tester, 780);
    expect(find.text('Inhalt Gruppe 1'), findsOneWidget);
    expect(find.text('Inhalt Gruppe 5'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('v042-category-5')));
    await tester.pumpAndSettle();
    expect(find.text('Inhalt Gruppe 5'), findsOneWidget);
    expect(find.text('Inhalt Gruppe 1'), findsNothing);
  });
}
