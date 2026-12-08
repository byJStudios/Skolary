import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/shared/widgets/floating_modal_sheet.dart';

void main() {
  for (final width in [360.0, 412.0, 820.0]) {
    testWidgets('floating sheet keeps rounded frame in safe area at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showSkolaryFloatingSheet<String>(
                    context: context,
                    builder: (ctx) => SafeArea(
                      child: ListTile(
                        title: const Text('Action'),
                        onTap: () => Navigator.pop(ctx, 'chosen'),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final frame = find.byKey(const ValueKey('skolary-floating-sheet-frame'));
      final material = tester.widget<Material>(frame);
      final shape = material.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(28));
      expect(shape.side.style, BorderStyle.solid);
      expect(material.clipBehavior, Clip.antiAlias);
      final rect = tester.getRect(frame);
      expect(rect.left, greaterThanOrEqualTo(18));
      expect(rect.right, lessThanOrEqualTo(width - 18));
      expect(rect.bottom, lessThanOrEqualTo(876));
      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      expect(result, 'chosen');
      expect(tester.takeException(), isNull);
    });
  }
}
