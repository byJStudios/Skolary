import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:schul_manager_2/features/settings/settings_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mountSettings(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 750);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV042SettingsLayout(
            labels: const [
              'Profil',
              'Darstellung',
              'Übersicht',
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
            oled: true,
            sections: [
              for (var index = 0; index < 7; index++)
                SizedBox(
                  height: 230,
                  child: Text('Einstellungen Abschnitt $index'),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Kapitel bleibt waehrend der Sprunganimation markiert', (
    tester,
  ) async {
    await mountSettings(tester);
    await tester.tap(find.byKey(const ValueKey('v042-category-3')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('v0491-active-category-3')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 55));
    expect(
      find.byKey(const ValueKey('v0491-active-category-3')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 85));
    expect(
      find.byKey(const ValueKey('v0491-active-category-3')),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('v0491-active-category-3')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Schneller zweiter Kapiteltipp hat Vorrang', (tester) async {
    await mountSettings(tester);
    await tester.tap(find.byKey(const ValueKey('v042-category-4')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    await tester.tap(find.byKey(const ValueKey('v042-category-1')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('v0491-active-category-1')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      find.byKey(const ValueKey('v0491-active-category-1')),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('v0491-active-category-1')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Eigene Wischgeste uebernimmt die Kapitelverfolgung', (
    tester,
  ) async {
    await mountSettings(tester);
    await tester.tap(find.byKey(const ValueKey('v042-category-3')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.drag(
      find.byKey(const ValueKey('v0491-settings-scroll')),
      const Offset(0, -1100),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('v0491-active-category-6')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
