import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';

void main() {
  test('viewport classes use real logical width', () {
    expect(
      JStudiosV065AdaptivePolicy.classify(430),
      JStudiosV065WindowClass.compact,
    );
    expect(
      JStudiosV065AdaptivePolicy.classify(599),
      JStudiosV065WindowClass.compact,
    );
    expect(
      JStudiosV065AdaptivePolicy.classify(600),
      JStudiosV065WindowClass.expanded,
    );
    expect(
      JStudiosV065AdaptivePolicy.classify(1000),
      JStudiosV065WindowClass.large,
    );
  });

  testWidgets('floating rail can collapse and expand without losing child', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 900);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    // Keep NavigationRail out of a const expression: Flutter validates the
    // destinations length in its constructor assertion at runtime.
    final navigation = NavigationRail(
      selectedIndex: 0,
      destinations: const [
        NavigationRailDestination(
          icon: Icon(Icons.home),
          label: Text('Overview'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.school),
          label: Text('Grades'),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              JStudiosV065FloatingRail(child: navigation),
              const Expanded(child: Text('Content')),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Content'), findsOneWidget);
    expect(find.byKey(const ValueKey('v065-rail-collapse')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v065-rail-collapse')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v065-rail-expand')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v065-rail-expand')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.home), findsOneWidget);
  });
}
