import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schul_manager_2/features/profile/photo_crop.dart';

void main() {
  testWidgets('drag inside photo viewport does not scroll the editor', (
    tester,
  ) async {
    final source = img.Image(width: 120, height: 180);
    for (final pixel in source) {
      pixel.r = 80;
      pixel.g = 120;
      pixel.b = 170;
    }
    final bytes = Uint8List.fromList(img.encodePng(source));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                await JStudiosV075PhotoCrop.show(context, bytes);
              },
              child: const Text('Edit avatar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit avatar'));
    await tester.pumpAndSettle();
    final viewport = find.byKey(const ValueKey('rc4-free-photo-pan'));
    expect(viewport, findsOneWidget);
    final scroller = tester.state<ScrollableState>(
      find.byType(Scrollable).last,
    );
    expect(scroller.position.pixels, 0);
    await tester.drag(viewport, const Offset(0, -125));
    await tester.pump();
    expect(scroller.position.pixels, closeTo(0, 1));
  });
}
