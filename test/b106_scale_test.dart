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

      var selectedIndex = 5;
      final key = GlobalKey();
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
                content: AnimatedSwitcher(
                  key: key,
                  duration: const Duration(milliseconds: 210),
                  child: Text('Work area', key: ValueKey(selectedIndex)),
                ),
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
      for (final scale in [3.0, 1.0, 2.0, 1.0]) {
        tester.view.physicalSize = Size(width / scale, 900);
        tester.platformDispatcher.textScaleFactorTestValue = scale == 3
            ? 1.5
            : 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final compact =
            JStudiosV040Navigation.modeForWidth(width / scale) ==
            JStudiosLayoutMode.compact;
        expect(
          find.byKey(const ValueKey('jstudios-bottom-pill')),
          compact ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(JStudiosV071NavigationCanvas),
          compact ? findsNothing : findsOneWidget,
        );
        expect(find.byType(AppBar), findsOneWidget);
        expect(find.text('Work area'), findsOneWidget);
      }
      await tester.tap(find.byIcon(Icons.home).first);
      await tester.pumpAndSettle();
      expect(selectedIndex, 0);
    });
  }
}
