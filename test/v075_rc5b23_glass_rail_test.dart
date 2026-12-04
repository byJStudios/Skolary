import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  testWidgets('b23 compact content extends beneath floating glass pill', (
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
            'Stundenplan',
            'Zeugnis',
            'Fächer',
            'Einstellungen',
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
          profileLabel: 'Profil',
          profileName: 'Test',
          moreLabel: 'Mehr',
          oled: true,
          content: const SizedBox.expand(
            key: ValueKey('b23-full-height-content'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final content = tester.getRect(
      find.byKey(const ValueKey('b23-full-height-content')),
    );
    final pill = tester.getRect(
      find.byKey(const ValueKey('jstudios-bottom-pill')),
    );
    expect(content.bottom, greaterThan(pill.top));
    expect(content.bottom, greaterThanOrEqualTo(pill.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'b23 rail overlay fades and slides without changing content width',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final controller = ValueNotifier<bool>(true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV071NavigationCanvas(
              dockWidth: 102,
              collapseForCalendar: true,
              collapseController: controller,
              activeDestination: 2,
              reduceMotion: false,
              content: const SizedBox.expand(
                key: ValueKey('b23-book-workspace'),
              ),
              railBuilder: (collapsed, onCollapse) => SizedBox(
                width: 92,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: IconButton(
                    key: const ValueKey('b23-rail-close'),
                    onPressed: () => onCollapse(true),
                    icon: const Icon(Icons.chevron_left),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final workspace = find.byKey(const ValueKey('b23-book-workspace'));
      final opacityFinder = find.byKey(const ValueKey('v075-b23-rail-opacity'));
      expect(tester.widget<AnimatedOpacity>(opacityFinder).opacity, 0.0);
      expect(tester.getSize(workspace).width, 900);
      controller.value = false;
      await tester.pump();
      expect(tester.widget<AnimatedOpacity>(opacityFinder).opacity, 1.0);
      await tester.pumpAndSettle();
      expect(tester.getSize(workspace).width, 900);
      await tester.tap(find.byKey(const ValueKey('b23-rail-close')));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(opacityFinder).opacity, 0.0);
      expect(tester.getSize(workspace).width, 900);
      expect(tester.takeException(), isNull);
    },
  );
}
