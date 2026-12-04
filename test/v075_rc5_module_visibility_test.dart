import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  const titles = <String>[
    'Overview',
    'Grades',
    'Calendar',
    'Report',
    'Subjects',
    'Settings',
    'Excuses',
    'Assessments',
  ];
  final icons = List<IconData>.filled(titles.length, Icons.widgets_outlined);

  Future<void> render(WidgetTester tester, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 850);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosV040Navigation(
          titles: titles,
          icons: icons,
          selectedIndex: 0,
          pinnedIndices: const [0, 1, 2, 5],
          enabledIndices: const [0, 2, 4, 5, 7],
          onSelect: (_) {},
          content: const Center(child: Text('Workspace')),
          onProfileTap: () {},
          profileLabel: 'Profile',
          profileName: 'Tester',
          moreLabel: 'More',
          reduceMotion: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('RC5: hidden modules absent from Fold rail and More', (
    tester,
  ) async {
    await render(tester, 820);
    expect(find.byKey(const ValueKey('v040-nav-1')), findsNothing);
    expect(find.byKey(const ValueKey('v040-nav-2')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v075-rc5-rail-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v040-more-1')), findsNothing);
    expect(find.byKey(const ValueKey('v040-more-3')), findsNothing);
    expect(find.byKey(const ValueKey('v040-more-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('v040-more-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RC5: hidden modules absent from compact More', (tester) async {
    await render(tester, 390);
    await tester.tap(find.byKey(const ValueKey('v040-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v040-more-1')), findsNothing);
    expect(find.byKey(const ValueKey('v040-more-3')), findsNothing);
    expect(find.byKey(const ValueKey('v040-more-4')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
