import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/oobe_strings.dart';
import 'package:schul_manager_2/features/onboarding/initial_language_screen.dart';
import 'package:schul_manager_2/features/onboarding/oobe_guide.dart';
import 'package:schul_manager_2/shared/design/prism_sweep.dart';

const infoKey = ValueKey('first-run-information-pane');
const controlsKey = ValueKey('first-run-controls-pane');
const previewKey = ValueKey('oobe-preview');

void main() {
  for (final (size, hinge, state) in [
    (
      const Size(720, 840),
      const Rect.fromLTWH(354, 0, 12, 840),
      ui.DisplayFeatureState.postureFlat,
    ),
    (
      const Size(840, 800),
      const Rect.fromLTWH(0, 390, 840, 20),
      ui.DisplayFeatureState.postureHalfOpened,
    ),
  ]) {
    testWidgets('reported hinge separates onboarding at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var folded = true;
      Widget host() => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: const EdgeInsets.only(top: 24, bottom: 20),
            textScaler: const TextScaler.linear(1.3),
            displayFeatures: folded
                ? [
                    ui.DisplayFeature(
                      bounds: hinge,
                      type: ui.DisplayFeatureType.hinge,
                      state: state,
                    ),
                  ]
                : [],
          ),
          child: child!,
        ),
        home: const OobeGuide(
          language: 'en',
          setupMode: true,
          legalGate: true,
          reduceMotion: true,
        ),
      );
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      final info = tester.getRect(find.byKey(infoKey));
      final controls = tester.getRect(find.byKey(controlsKey));
      expect(info.overlaps(hinge), isFalse);
      expect(controls.overlaps(hinge), isFalse);
      expect(info.overlaps(controls), isFalse);
      if (hinge.height > hinge.width) {
        expect(info.right, lessThan(controls.left));
      } else {
        expect(info.bottom, lessThan(controls.top));
      }
      expect(find.text(OobeStrings('en').step(4, 6)), findsOneWidget);
      final preview = find.byKey(previewKey);
      expect(preview, findsOneWidget);
      final bounds = tester.getRect(preview);
      final nextBounds = tester.getRect(
        find.byKey(const ValueKey('oobe-next')),
      );
      expect(info.contains(bounds.center), isTrue);
      final lunar = find.byKey(const ValueKey('oobe-preset-16'));
      expect(lunar, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(lunar), alignment: .5);
      await tester.pumpAndSettle();
      expect(tester.getRect(preview), bounds);
      expect(
        tester.getRect(find.byKey(const ValueKey('oobe-next'))),
        nextBounds,
      );
      expect(controls.contains(tester.getCenter(lunar)), isTrue);
      await tester.tap(lunar);
      await tester.pumpAndSettle();
      expect(tester.widget<PrismDesignPreview>(preview).name, 'Lunar');
      folded = false;
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(find.byKey(infoKey), findsOneWidget);
      expect(
        tester.getRect(find.byKey(infoKey)).right,
        lessThanOrEqualTo(tester.getRect(find.byKey(controlsKey)).left),
      );
      expect(tester.widget<PrismDesignPreview>(preview).name, 'Lunar');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('language gate has one form across reported book hinge', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 840);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var selected = 'en';
    var continued = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            displayFeatures: const [
              ui.DisplayFeature(
                bounds: Rect.fromLTWH(354, 0, 12, 840),
                type: ui.DisplayFeatureType.hinge,
                state: ui.DisplayFeatureState.postureHalfOpened,
              ),
            ],
          ),
          child: child!,
        ),
        home: StatefulBuilder(
          builder: (context, setState) => InitialLanguageScreen(
            selected: selected,
            saving: false,
            failed: false,
            onSelect: (value) => setState(() => selected = value),
            onContinue: () => continued++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('first-language-de'));
    expect(tile, findsOneWidget);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(selected, 'de');
    expect(continued, 0);
    final next = find.byKey(const ValueKey('first-language-continue'));
    await tester.ensureVisible(next);
    await tester.tap(next);
    expect(continued, 1);
    expect(tester.takeException(), isNull);
  });
}
