import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/shared/widgets/web_source_offer.dart';

void main() {
  test('source offer is tied to one immutable public commit', () {
    const pin = String.fromEnvironment('SKOLARY_WEB_SOURCE_COMMIT');
    expect(WebSourceOffer.configured, RegExp(r'^[a-f0-9]{40}$').hasMatch(pin));
    expect(WebSourceOffer.available, kIsWeb && WebSourceOffer.configured);
    if (!WebSourceOffer.configured) return;
    expect(
      WebSourceOffer.treeUri.toString(),
      'https://github.com/byJStudios/Skolary/tree/$pin',
    );
    expect(
      WebSourceOffer.archiveUri.toString(),
      'https://github.com/byJStudios/Skolary/archive/$pin.zip',
    );
  });

  for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
    testWidgets('source links wrap at phone width in $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: WebSourceOffer(language: language)),
        ),
      );
      final expected = WebSourceOffer.configured
          ? findsOneWidget
          : findsNothing;
      expect(find.byKey(const ValueKey('skolary-web-source-tree')), expected);
      expect(find.byKey(const ValueKey('skolary-web-source-zip')), expected);
      expect(tester.takeException(), isNull);
    });
  }
}
