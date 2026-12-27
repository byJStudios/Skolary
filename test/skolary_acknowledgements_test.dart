import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/features/settings/skolary_acknowledgements.dart';

void main() {
  testWidgets(
    'dedicated acknowledgement button opens readable credits on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SkolaryAcknowledgementsButton(language: 'de')),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('skolary-acknowledgements')));
      await tester.pumpAndSettle();
      expect(find.text('Danksagungen & Mitwirkende'), findsOneWidget);
      expect(find.text('Sebastian Schmidt'), findsOneWidget);
      expect(
        find.textContaining('Ein besonderer Dank gilt dem Morphe-Team'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('skolary-third-party-licenses')),
        180,
      );
      expect(find.text('Drittanbieter-Lizenzen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
    testWidgets('credits content is present in $language', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: SkolaryAcknowledgementsPage(language: language)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sebastian Schmidt'), findsOneWidget);
      expect(find.text('Lerntoolbox'), findsOneWidget);
      expect(find.text('Morphe'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Mornye'), 150);
      expect(find.text('Mornye'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('skolary-third-party-licenses')),
        150,
      );
      expect(find.text('Flutter · Dart · Material 3'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('skolary-beta-tester-credits')),
        150,
      );
      double lastTop = -1;
      for (final name in const [
        'Leon Bossert',
        'Maksim Schneider',
        'Maximilian Makarow',
      ]) {
        expect(find.text(name), findsOneWidget);
        final top = tester.getTopLeft(find.text(name)).dy;
        expect(top, greaterThan(lastTop));
        lastTop = top;
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('software license review is explicit and loads exact text', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: SkolaryAcknowledgementsPage(language: 'en')),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(
      const ValueKey('skolary-software-license-review'),
    );
    await tester.scrollUntilVisible(button, 150);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Skolary · GPL-3.0-only'), findsOneWidget);
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.data, contains('GNU GENERAL PUBLIC LICENSE'));
    expect(text.data, contains('GPL-3.0-only'));
    expect(tester.takeException(), isNull);
  });
}
