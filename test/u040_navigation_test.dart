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

  testWidgets(
    'Workspace header stays aligned across compact and wide layouts',
    (tester) async {
      await setScreen(tester, 320);
      var syncTaps = 0;
      for (final width in [320.0, 390.0, 600.0, 760.0, 1000.0, 1440.0]) {
        tester.view.physicalSize = Size(width, 900);
        for (final dark in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData.light(),
              darkTheme: ThemeData.dark(),
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              home: JStudiosV040Navigation(
                titles: titles,
                icons: icons,
                selectedIndex: 0,
                onSelect: (_) {},
                onProfileTap: () {},
                profileLabel: 'Profil',
                profileName: 'Testperson',
                moreLabel: 'Mehr',
                oled: dark,
                reduceMotion: true,
                showDeveloperBadge: true,
                syncBadge: IconButton(
                  key: const ValueKey('header-test-sync'),
                  icon: const Icon(Icons.cloud_done_outlined),
                  onPressed: () => syncTaps++,
                ),
                content: const Center(child: Text('Dashboard-Inhalt')),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final header = tester.getRect(find.byType(AppBar));
          final logo = tester.getRect(
            find.byKey(const ValueKey('skolary-workspace-wordmark')),
          );
          final sync = tester.getRect(
            find.byKey(const ValueKey('header-test-sync')),
          );
          expect(logo.left, greaterThanOrEqualTo(header.left));
          expect(logo.right, lessThan(sync.left));
          expect(logo.top, greaterThanOrEqualTo(header.top));
          expect(logo.bottom, lessThanOrEqualTo(header.bottom));
          expect(sync.right, lessThanOrEqualTo(header.right));
          await tester.tap(find.byKey(const ValueKey('header-test-sync')));
        }
      }
      expect(syncTaps, 12);
    },
  );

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
