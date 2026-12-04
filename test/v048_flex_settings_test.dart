import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/shared/layout/flex_mode.dart';
import 'package:schul_manager_2/shared/layout/flex_layout.dart';
import 'package:schul_manager_2/features/settings/flex_settings.dart';

const _tabletop = ui.DisplayFeature(
  bounds: Rect.fromLTWH(0, 400, 900, 0),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureHalfOpened,
);

const _book = ui.DisplayFeature(
  bounds: Rect.fromLTWH(450, 0, 0, 800),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureHalfOpened,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('v0.4.8 Falzabstand ist moderat auf 18 dp erweitert', () {
    final horizontal = JStudiosV047PaneGeometry.resolve(
      size: const Size(900, 730),
      localFold: const Rect.fromLTWH(0, 310, 900, 0),
      posture: JStudiosFlexPosture.tabletop,
    )!;
    expect(horizontal.information.bottom, 292);
    expect(horizontal.controls.top, 328);

    final vertical = JStudiosV047PaneGeometry.resolve(
      size: const Size(780, 730),
      localFold: const Rect.fromLTWH(326, 0, 0, 730),
      posture: JStudiosFlexPosture.book,
    )!;
    expect(vertical.information.right, 308);
    expect(vertical.controls.left, 344);
  });

  Future<void> mount(
    WidgetTester tester,
    ValueNotifier<List<ui.DisplayFeature>> features,
    ValueChanged<bool> change,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final settings = AppSettingsController(storageScope: 'v048-fold-test');
    await settings.load();
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => ValueListenableBuilder<List<ui.DisplayFeature>>(
            valueListenable: features,
            builder: (context, value, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(displayFeatures: value),
              child: Scaffold(
                appBar: AppBar(title: const Text('Skolary')),
                body: Row(
                  children: [
                    const SizedBox(width: 120, child: Text('Navigation')),
                    Expanded(
                      child: JStudiosV048FlexSettings(
                        settings: settings,
                        texts: const AppStrings('de'),
                        content: FilledButton(
                          key: const ValueKey('v048-settings-button'),
                          onPressed: () => change(true),
                          child: const Text('Einstellung ändern'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('v0.4.8 flach zeigt die bekannten Einstellungen', (tester) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([]);
    addTearDown(features.dispose);
    await mount(tester, features, (_) {});
    expect(find.byKey(const ValueKey('v048-settings-normal')), findsOneWidget);
    expect(find.byKey(const ValueKey('v047-information-pane')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.8 Tischmodus zeigt Einstellungen unter dem Knick', (
    tester,
  ) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([_tabletop]);
    addTearDown(features.dispose);
    var changed = false;
    await mount(tester, features, (value) => changed = value);
    final top = tester.getRect(
      find.byKey(const ValueKey('v047-information-pane')),
    );
    final bottom = tester.getRect(
      find.byKey(const ValueKey('v047-controls-pane')),
    );
    expect(top.bottom, lessThanOrEqualTo(382));
    expect(bottom.top, greaterThanOrEqualTo(418));
    await tester.tap(find.byKey(const ValueKey('v048-settings-button')));
    await tester.pumpAndSettle();
    expect(changed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.8 Buchmodus respektiert linke Navigation und Falz', (
    tester,
  ) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([_book]);
    addTearDown(features.dispose);
    await mount(tester, features, (_) {});
    final left = tester.getRect(
      find.byKey(const ValueKey('v047-information-pane')),
    );
    final right = tester.getRect(
      find.byKey(const ValueKey('v047-controls-pane')),
    );
    expect(left.right, lessThanOrEqualTo(432));
    expect(right.left, greaterThanOrEqualTo(468));
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.8 wechselt animiert hinein und wieder hinaus', (
    tester,
  ) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([]);
    addTearDown(features.dispose);
    await mount(tester, features, (_) {});
    expect(find.byKey(const ValueKey('v048-settings-normal')), findsOneWidget);

    features.value = [_tabletop];
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v047-information-pane')), findsOneWidget);
    expect(find.byKey(const ValueKey('v048-settings-normal')), findsNothing);

    features.value = [];
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v048-settings-normal')), findsOneWidget);
    expect(find.byKey(const ValueKey('v047-information-pane')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
