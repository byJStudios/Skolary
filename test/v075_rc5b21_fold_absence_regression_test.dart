import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/shared/layout/flex_mode.dart';
import 'package:schul_manager_2/shared/layout/flex_layout.dart';
import 'package:schul_manager_2/features/excuses/excuses.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';

void main() {
  test('Book hinge permits a narrower read-only information pane', () {
    final layout = JStudiosV047PaneGeometry.resolve(
      size: const Size(660, 800),
      localFold: const Rect.fromLTWH(220, 0, 8, 800),
      posture: JStudiosFlexPosture.book,
    );
    expect(layout, isNotNull);
    expect(layout!.information.right, lessThan(220));
    expect(layout.controls.left, greaterThan(228));
    expect(layout.information.width, greaterThanOrEqualTo(152));
    expect(layout.controls.width, greaterThanOrEqualTo(230));
  });

  test('Excuse handoff preserves date, net duration and clock interval', () {
    final initial = JStudiosV074ExcusePrefill(
      day: DateTime(2026, 11, 12),
      fromMinute: 470,
      toMinute: 560,
      netMinutes: 90,
      note: 'Arzttermin',
    );
    expect(initial.hours, 1);
    expect(initial.minutes, 30);
    expect(JStudiosV074ExcusePrefill.clock(initial.fromMinute), '07:50');
    expect(JStudiosV074ExcusePrefill.clock(initial.toMinute), '09:20');
    expect(initial.note, 'Arzttermin');
  });

  testWidgets('Fold canvas and rail share exactly one collapse state', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(820, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV071NavigationCanvas(
            dockWidth: 102,
            collapseForCalendar: true,
            reduceMotion: true,
            content: const SizedBox.expand(key: ValueKey('fold-workspace')),
            railBuilder: (collapsed, update) => JStudiosV065FloatingRail(
              collapsed: collapsed,
              collapseForCalendar: true,
              reduceMotion: true,
              onCollapsedChanged: update,
              child: const SizedBox(width: 82, height: 400),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('fold-workspace'))).width,
      820,
    );
    await tester.tap(find.byKey(const ValueKey('v065-rail-expand')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('fold-workspace'))).width,
      718,
    );
    expect(find.byKey(const ValueKey('v065-rail-collapse')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v065-rail-collapse')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('fold-workspace'))).width,
      820,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Rail has no More destination if all enabled modules are pinned',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(820, 900);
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
              'Entschuldigungen',
              'Arbeiten',
            ],
            icons: List<IconData>.filled(8, Icons.apps_outlined),
            selectedIndex: 0,
            pinnedIndices: const [0, 1, 2],
            enabledIndices: const [0, 1, 2],
            onSelect: (_) {},
            content: const Center(child: Text('Workspace')),
            onProfileTap: () {},
            profileLabel: 'Profil',
            profileName: 'Test',
            moreLabel: 'Mehr',
            reduceMotion: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v075-rc5-rail-more')), findsNothing);
      expect(find.text('Workspace'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
