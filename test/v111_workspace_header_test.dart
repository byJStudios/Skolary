import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/shared/design/workspace_header.dart';

void main() {
  for (final width in [390.0, 900.0, 1400.0]) {
    testWidgets('Header clips scrolling content at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = ScrollController();
      addTearDown(controller.dispose);
      Widget host(bool enabled) => MaterialApp(
        home: JStudiosV040Navigation(
          titles: const [
            'Home',
            'Grades',
            'Calendar',
            'Report',
            'Subjects',
            'Settings',
          ],
          icons: List.filled(6, Icons.widgets_outlined),
          selectedIndex: 0,
          onSelect: (_) {},
          onProfileTap: () {},
          profileLabel: 'Profile',
          profileName: 'Fixture',
          moreLabel: 'More',
          glassEnabled: enabled,
          reduceMotion: true,
          content: HeaderViewport(
            builder: (top) => ListView(
              controller: controller,
              padding: EdgeInsets.only(top: top),
              children: const [
                SizedBox(height: 180, child: Text('First')),
                SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      );
      await tester.pumpWidget(host(true));
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byType(AppBar));
      final blur = find.byKey(const ValueKey('workspace-header-blur'));
      expect(blur, findsNothing);
      expect(tester.getTopLeft(find.text('First')).dy, bar.bottom);
      controller.jumpTo(32);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('First')).dy, bar.bottom - 32);
      expect(tester.getRect(blur), bar);
      expect(
        find.ancestor(of: blur, matching: find.byType(ClipRect)),
        findsWidgets,
      );
      await tester.pumpWidget(host(false));
      await tester.pumpAndSettle();
      expect(blur, findsNothing);
      await tester.pumpWidget(host(true));
      await tester.pumpAndSettle();
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(blur, findsNothing);
    });
  }
}
