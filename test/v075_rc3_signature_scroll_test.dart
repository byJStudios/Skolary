import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';

void main() {
  testWidgets('drawn strokes stay in signature pad, parent does not scroll', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final key = GlobalKey<JStudiosSignaturePadState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            children: [
              const SizedBox(height: 60),
              JStudiosSignaturePad(key: key, height: 180),
              const SizedBox(height: 1300),
            ],
          ),
        ),
      ),
    );
    final rect = tester.getRect(
      find.byKey(const ValueKey('jstudios-signature-canvas')),
    );
    final gesture = await tester.startGesture(
      rect.topLeft + const Offset(50, 90),
    );
    await gesture.moveBy(const Offset(10, -50));
    await gesture.up();
    await tester.pump();
    expect(key.currentState!.isBlank, isFalse);
    expect(controller.offset, 0);
    expect(tester.takeException(), isNull);
  });
}
