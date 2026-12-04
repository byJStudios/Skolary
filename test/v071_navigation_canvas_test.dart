import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  testWidgets('collapsed glass overlay gives full width to app content', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV071NavigationCanvas(
            dockWidth: 100,
            collapseForCalendar: true,
            reduceMotion: true,
            content: const ColoredBox(
              color: Colors.black,
              child: SizedBox.expand(key: ValueKey('v071-app-content')),
            ),
            railBuilder: (collapsed, onCollapse) => Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => onCollapse(false),
                icon: const Icon(Icons.chevron_right),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('v071-app-content'))).width,
      900,
    );
    // The handle no longer reserves a 76dp full-width black strip.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('v071-app-content'))).dy,
      0,
    );
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('v071-app-content'))).width,
      800,
    );
    expect(tester.takeException(), isNull);
  });
}
