import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  testWidgets('Fold rail displays only pinned modules plus More', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(820, 700);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    int? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosV040Navigation(
          titles: const [
            'Overview',
            'Grades',
            'Calendar',
            'Report',
            'Subjects',
            'Settings',
            'Excuses',
            'Assessments',
          ],
          icons: List<IconData>.filled(8, Icons.widgets_outlined),
          selectedIndex: 0,
          pinnedIndices: const [0, 2],
          onSelect: (index) => selection = index,
          content: const Center(child: Text('Workspace')),
          profileLabel: 'Profile',
          profileName: 'Tester',
          moreLabel: 'More',
          onProfileTap: () {},
          reduceMotion: true,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('v040-nav-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('v040-nav-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('v040-nav-1')), findsNothing);
    expect(find.byKey(const ValueKey('v040-nav-7')), findsNothing);
    expect(find.byKey(const ValueKey('v075-rc5-rail-more')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v075-rc5-rail-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v040-more-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('v040-more-0')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('v040-more-1')));
    await tester.pumpAndSettle();
    expect(selection, 1);
    expect(tester.takeException(), isNull);
  });
}
