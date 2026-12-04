import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  final titles = [
    'Übersicht',
    'Noten',
    'Fehlzeiten',
    'Zeugnis',
    'Fächer',
    'Einstellungen',
  ];

  final icons = [
    Icons.dashboard_outlined,
    Icons.school_outlined,
    Icons.event_busy_outlined,
    Icons.analytics_outlined,
    Icons.tune_outlined,
    Icons.settings_outlined,
  ];

  Future<void> setScreen(WidgetTester tester, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Widget createApp({
    required ValueChanged<int> onNavigate,
    VoidCallback? onProfile,
  }) {
    return MaterialApp(
      home: JStudiosV040Navigation(
        titles: titles,
        icons: icons,
        selectedIndex: 0,
        onSelect: onNavigate,
        onProfileTap: onProfile ?? () {},
        profileLabel: 'Profil',
        profileName: 'Testperson',
        moreLabel: 'Mehr',
        oled: true,
        reduceMotion: true,
        content: const Center(child: Text('Dashboard-Inhalt')),
      ),
    );
  }

  testWidgets('Compact zeigt Bottom-Pill ohne Rail', (tester) async {
    await setScreen(tester, 390);

    await tester.pumpWidget(createApp(onNavigate: (_) {}));

    expect(find.byKey(const ValueKey('jstudios-bottom-pill')), findsOneWidget);

    expect(find.byKey(const ValueKey('jstudios-rail')), findsNothing);

    expect(find.byKey(const ValueKey('v040-profile')), findsOneWidget);
  });

  testWidgets('Mittlere Breite zeigt Navigation Rail', (tester) async {
    await setScreen(tester, 760);

    await tester.pumpWidget(createApp(onNavigate: (_) {}));

    expect(find.byKey(const ValueKey('jstudios-rail')), findsOneWidget);

    expect(find.byKey(const ValueKey('jstudios-bottom-pill')), findsNothing);
  });

  testWidgets('Desktop zeigt vollständige Sidebar', (tester) async {
    await setScreen(tester, 1250);

    await tester.pumpWidget(createApp(onNavigate: (_) {}));

    expect(find.byKey(const ValueKey('jstudios-sidebar')), findsOneWidget);
    expect(find.text('JStudios'), findsNothing);

    expect(find.byKey(const ValueKey('jstudios-bottom-pill')), findsNothing);
  });

  testWidgets('Mehr öffnet zusätzliche Navigationsziele', (tester) async {
    await setScreen(tester, 390);

    int? destination;

    await tester.pumpWidget(
      createApp(
        onNavigate: (index) {
          destination = index;
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('v040-more')));

    await tester.pumpAndSettle();

    expect(find.text('Fächer'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('v040-more-4')));

    await tester.pumpAndSettle();

    expect(destination, 4);
  });
}
