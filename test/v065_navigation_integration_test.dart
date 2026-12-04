import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  for (final width in [760.0, 1250.0]) {
    testWidgets('v0.6.5 dock toggles safely at width $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 500);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var selectedIndex = 0;
      var profileClicks = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setParentState) {
              return JStudiosV040Navigation(
                titles: const [
                  'Start',
                  'Noten',
                  'Fehlzeiten',
                  'Plan',
                  'Profil',
                  'Einstellungen',
                ],
                icons: const [
                  Icons.home,
                  Icons.grade,
                  Icons.event_busy,
                  Icons.calendar_month,
                  Icons.person,
                  Icons.settings,
                ],
                selectedIndex: selectedIndex,
                onSelect: (index) =>
                    setParentState(() => selectedIndex = index),
                content: const Center(child: Text('Work area')),
                onProfileTap: () => profileClicks++,
                profileLabel: 'Profil',
                profileName: 'Test',
                moreLabel: 'Mehr',
                reduceMotion: false,
              );
            },
          ),
        ),
      );
      expect(find.text('Work area'), findsOneWidget);
      expect(find.byKey(const ValueKey('v065-rail-collapse')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('v065-rail-collapse')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('v065-rail-expand')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('v065-rail-expand')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Work area'), findsOneWidget);
      expect(profileClicks, 0);
    });
  }
}
