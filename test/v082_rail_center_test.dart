import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  testWidgets('medium rail more, pinned destinations and profile share axis', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 840);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosV040Navigation(
          titles: const [
            'Home',
            'Grades',
            'Calendar',
            'Report',
            'Subjects',
            'Settings',
          ],
          icons: const [
            Icons.dashboard,
            Icons.school,
            Icons.calendar_month,
            Icons.grade,
            Icons.book,
            Icons.settings,
          ],
          selectedIndex: 0,
          onSelect: (_) {},
          onProfileTap: () {},
          profileLabel: 'Profile',
          profileName: 'Test',
          moreLabel: 'More',
          oled: true,
          reduceMotion: true,
          content: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rail = tester
        .getCenter(find.byKey(const ValueKey('jstudios-rail')))
        .dx;
    final more = find.byKey(const ValueKey('v075-rc5-rail-more'));
    expect(tester.getCenter(more).dx, closeTo(rail, .1));
    expect(
      tester.getCenter(find.byIcon(Icons.apps_rounded)).dx,
      closeTo(rail, .1),
    );
    for (final index in [0, 1, 2]) {
      expect(
        tester.getCenter(find.byKey(ValueKey('v040-nav-$index'))).dx,
        closeTo(rail, .1),
      );
    }
    expect(
      tester.getCenter(find.byKey(const ValueKey('v040-profile'))).dx,
      closeTo(rail, .1),
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
