import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/shared/layout/flex_layout.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';

const _book = ui.DisplayFeature(
  bounds: Rect.fromLTWH(450, 0, 0, 800),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureHalfOpened,
);

void main() {
  testWidgets('B22 collapsed rail does not reserve a black top stripe', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final controller = ValueNotifier<bool>(false);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV071NavigationCanvas(
            dockWidth: 102,
            collapseForCalendar: true,
            collapseController: controller,
            activeDestination: 2,
            reduceMotion: true,
            content: const SizedBox.expand(key: ValueKey('b22-content')),
            railBuilder: (collapsed, onCollapse) => JStudiosV065FloatingRail(
              collapsed: collapsed,
              reduceMotion: true,
              onCollapsedChanged: onCollapse,
              child: const SizedBox(width: 82, height: 360),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.value, isTrue);
    expect(tester.getTopLeft(find.byKey(const ValueKey('b22-content'))).dy, 0);
    expect(
      tester.getSize(find.byKey(const ValueKey('b22-content'))).width,
      900,
    );
    expect(find.byKey(const ValueKey('v065-rail-expand')), findsNothing);
    controller.value = false;
    await tester.pumpAndSettle();
    // Book overlay must not squeeze the two pane content.
    expect(
      tester.getSize(find.byKey(const ValueKey('b22-content'))).width,
      900,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'B22 existing form keeps unsaved input when Book posture changes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final features = ValueNotifier<List<ui.DisplayFeature>>([]);
      addTearDown(features.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<List<ui.DisplayFeature>>(
            valueListenable: features,
            builder: (context, current, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(displayFeatures: current),
              child: Scaffold(
                appBar: AppBar(title: const Text('Skolary')),
                body: JStudiosV047FoldSafeForm(
                  information: const JStudiosV047FormOverview(
                    icon: Icons.edit_note,
                    title: 'Formular',
                    description: 'Bereits eingegebene Daten bleiben erhalten.',
                  ),
                  child: const Center(
                    child: TextField(key: ValueKey('b22-typed-field')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('b22-typed-field')),
        'Behalten',
      );
      features.value = const [_book];
      await tester.pumpAndSettle();
      final left = tester.getRect(
        find.byKey(const ValueKey('v075-b22-form-context-pane')),
      );
      final right = tester.getRect(
        find.byKey(const ValueKey('v075-b22-single-form-slot')),
      );
      expect(left.right, lessThan(450));
      expect(right.left, greaterThan(450));
      expect(find.text('Behalten'), findsOneWidget);
      features.value = const [];
      await tester.pumpAndSettle();
      expect(find.text('Behalten'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
