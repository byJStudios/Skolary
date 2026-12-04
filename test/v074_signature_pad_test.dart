import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';

void main() {
  testWidgets('signature field is directly writable and clearable', (
    tester,
  ) async {
    final key = GlobalKey<JStudiosSignaturePadState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 340, child: JStudiosSignaturePad(key: key)),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('jstudios-signature-canvas')),
      findsOneWidget,
    );
    expect(key.currentState!.isBlank, isTrue);
    final top = tester.getTopLeft(
      find.byKey(const ValueKey('jstudios-signature-canvas')),
    );
    final gesture = await tester.startGesture(top + const Offset(30, 40));
    await gesture.moveBy(const Offset(80, 20));
    await gesture.up();
    await tester.pump();
    expect(key.currentState!.isBlank, isFalse);
    // Picture.toImage/ByteData need real engine callbacks. Awaiting them in
    // testWidgets' FakeAsync zone can deadlock indefinitely on Windows.
    // Keep a real-time timeout so a rasterization regression fails quickly.
    final bytes = await tester.runAsync(
      () => key.currentState!.asPng().timeout(const Duration(seconds: 15)),
    );
    expect(tester.takeException(), isNull);
    expect(bytes, isNotNull);
    expect(bytes!, isNotEmpty);
    key.currentState!.clear();
    await tester.pump();
    expect(key.currentState!.isBlank, isTrue);
  });
}
