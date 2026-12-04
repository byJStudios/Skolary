import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  testWidgets('Compact Layout: Navigation bleibt unten und Inhalt sichtbar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosV040Navigation(
          titles: const [
            'Übersicht',
            'Noten',
            'Fehlzeiten',
            'Zeugnis',
            'Fächer',
            'Einstellungen',
          ],
          icons: const [
            Icons.dashboard_outlined,
            Icons.school_outlined,
            Icons.event_busy_outlined,
            Icons.analytics_outlined,
            Icons.tune_outlined,
            Icons.settings_outlined,
          ],
          selectedIndex: 0,
          onSelect: (_) {},
          onProfileTap: () {},
          profileLabel: 'Profil',
          profileName: 'Testperson',
          moreLabel: 'Mehr',
          reduceMotion: true,
          content: const Center(child: Text('Dashboard sichtbar')),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final pill = tester.getRect(
      find.byKey(const ValueKey('jstudios-bottom-pill')),
    );

    // Die Pille darf nicht den Bildschirm ausfuellen.
    expect(pill.height, lessThan(90));

    // Bei 844 px Hoehe muss sie unten liegen.
    expect(pill.bottom, greaterThan(750));

    // AppBar und Dashboard muessen vorhanden sein.
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Dashboard sichtbar'), findsOneWidget);
  });
}
