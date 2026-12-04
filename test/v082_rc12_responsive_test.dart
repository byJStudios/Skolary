import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/onboarding/initial_language_screen.dart';
import 'package:schul_manager_2/features/onboarding/oobe_guide.dart';
import 'package:schul_manager_2/features/settings/settings_layout.dart';
import 'package:schul_manager_2/shared/l10n/calendar_locale.dart';

void main() {
  test('localized record counts use grammatical forms', () {
    expect(JStudiosV075RC2Locale.entryCount('de', 1), '1 Eintrag');
    expect(JStudiosV075RC2Locale.entryCount('de', 2), '2 Eintr\u00e4ge');
    expect(
      JStudiosV075RC2Locale.entryCount('ru', 21),
      '21 \u0437\u0430\u043f\u0438\u0441\u044c',
    );
    expect(
      JStudiosV075RC2Locale.entryCount('ru', 12),
      '12 \u0437\u0430\u043f\u0438\u0441\u0435\u0439',
    );
    expect(JStudiosV075RC2Locale.entryCount('pl', 22), '22 wpisy');
    expect(JStudiosV075RC2Locale.entryCount('tr', 5), '5 kay\u0131t');
  });
  testWidgets(
    'large tablet uses right-hand controls from language through design',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const info = ValueKey('first-run-information-pane');
      const control = ValueKey('first-run-controls-pane');
      await tester.pumpWidget(
        MaterialApp(
          home: InitialLanguageScreen(
            selected: 'de',
            saving: false,
            failed: false,
            onSelect: (_) {},
            onContinue: () {},
            legalGate: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final initial = tester.getRect(find.byKey(info));
      final controls = tester.getRect(find.byKey(control));
      expect(initial.right, lessThan(controls.left));
      expect(controls.width, greaterThan(450));
      expect(
        controls.contains(
          tester.getCenter(find.byKey(const ValueKey('first-language-de'))),
        ),
        isTrue,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: OobeGuide(
            language: 'de',
            setupMode: true,
            appearanceOnly: true,
            legalGate: true,
            reduceMotion: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(info)), initial);
      expect(tester.getRect(find.byKey(control)), controls);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('German Fold settings labels break only at word boundaries', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(570, 790);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const labels = [
      'Entschuldigungen',
      'OneDrive & Synchronisation',
      'Datenschutz & Datenverwaltung',
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV042SettingsLayout(
            sections: const [
              SizedBox(height: 300),
              SizedBox(height: 300),
              SizedBox(height: 300),
            ],
            labels: labels,
            icons: const [Icons.edit, Icons.cloud, Icons.shield],
            oled: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < labels.length; i++) {
      final finder = find.descendant(
        of: find.byKey(ValueKey('v042-category-$i')),
        matching: find.byType(Text),
      );
      final text = tester.widget<Text>(finder);
      expect(text.data!.replaceAll('\n', ' '), labels[i]);
      expect(text.softWrap, isFalse);
      final painter = TextPainter(
        text: TextSpan(text: text.data, style: text.style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: tester.getSize(finder).width);
      expect(
        painter.computeLineMetrics().every(
          (l) => l.width <= tester.getSize(finder).width + .1,
        ),
        isTrue,
      );
      painter.dispose();
    }
    expect(tester.takeException(), isNull);
  });
}
