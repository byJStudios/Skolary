import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:schul_manager_2/features/settings/settings_layout.dart';
import 'package:schul_manager_2/shared/layout/flex_layout.dart';
import 'package:schul_manager_2/shared/layout/flex_mode.dart';

const _tabletop = ui.DisplayFeature(
  bounds: Rect.fromLTWH(0, 340, 900, 0),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureHalfOpened,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mountSettings(
    WidgetTester tester, {
    double width = 900,
    double height = 750,
    List<ui.DisplayFeature> features = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(displayFeatures: features),
            child: Scaffold(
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
                  for (var i = 0; i < 7; i++)
                    SizedBox(height: 230, child: Text('Inhalt Gruppe $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Innendisplay: links fest, rechts alle Kapitel scrollbar', (
    tester,
  ) async {
    await mountSettings(tester);
    expect(
      find.byKey(const ValueKey('v0491-fixed-categories')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('v0491-settings-scroll')), findsOneWidget);
    expect(find.text('Inhalt Gruppe 0'), findsOneWidget);
    expect(find.text('Inhalt Gruppe 6'), findsOneWidget);

    final sidebarBefore = tester.getTopLeft(
      find.byKey(const ValueKey('v0491-fixed-categories')),
    );
    await tester.drag(
      find.byKey(const ValueKey('v0491-settings-scroll')),
      const Offset(0, -850),
    );
    await tester.pumpAndSettle();
    final sidebarAfter = tester.getTopLeft(
      find.byKey(const ValueKey('v0491-fixed-categories')),
    );
    expect(sidebarAfter, sidebarBefore);
    expect(find.byKey(const ValueKey('v0491-active-category-0')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Kapitelauswahl springt im gleichen durchgehenden Scrollbereich',
    (tester) async {
      await mountSettings(tester);
      await tester.tap(find.byKey(const ValueKey('v042-category-3')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('v0491-active-category-3')),
        findsOneWidget,
      );
      expect(find.text('Inhalt Gruppe 0'), findsOneWidget);
      expect(find.text('Inhalt Gruppe 6'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Tischmodus nutzt die einspaltige Settings-Ansicht', (
    tester,
  ) async {
    await mountSettings(tester, features: const [_tabletop]);
    expect(find.byKey(const ValueKey('v0491-fixed-categories')), findsNothing);
    expect(
      find.byKey(const ValueKey('v0491-settings-compact-scroll')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('Flex-Geometrie haelt zusaetzliche Bodenfreiheit ein', () {
    final tabletop = JStudiosV047PaneGeometry.resolve(
      size: const Size(900, 690),
      localFold: const Rect.fromLTWH(0, 300, 900, 0),
      posture: JStudiosFlexPosture.tabletop,
      bottomInset: 28,
    )!;
    expect(tabletop.controls.bottom, 650);
    final book = JStudiosV047PaneGeometry.resolve(
      size: const Size(900, 690),
      localFold: const Rect.fromLTWH(440, 0, 0, 690),
      posture: JStudiosFlexPosture.book,
      bottomInset: 28,
    )!;
    expect(book.controls.bottom, 650);
    expect(book.information.bottom, 650);
  });
}
