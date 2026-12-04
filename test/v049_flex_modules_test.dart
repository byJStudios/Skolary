import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/shared/layout/flex_module.dart';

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

  Future<void> mount(
    WidgetTester tester,
    ValueNotifier<List<ui.DisplayFeature>> features, {
    int module = 1,
    ValueChanged<int>? onNavigate,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final settings = AppSettingsController(storageScope: 'v049-flex-test');
    await settings.load();
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => ValueListenableBuilder<List<ui.DisplayFeature>>(
            valueListenable: features,
            builder: (context, displayFeatures, _) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(displayFeatures: displayFeatures),
              child: Scaffold(
                appBar: AppBar(title: const Text('Skolary')),
                body: Row(
                  children: [
                    const SizedBox(width: 120, child: Text('Navigation')),
                    Expanded(
                      child: JStudiosV049FlexModule(
                        index: module,
                        settings: settings,
                        texts: const AppStrings('de'),
                        onNavigate: onNavigate ?? (_) {},
                        fallback: const Center(child: Text('Alte Modulseite')),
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

  testWidgets('v0.4.9 flach: alle vier Module behalten ihre alte Seite', (
    tester,
  ) async {
    for (var module = 1; module <= 4; module++) {
      final features = ValueNotifier<List<ui.DisplayFeature>>([]);
      addTearDown(features.dispose);
      await mount(tester, features, module: module);
      expect(find.text('Alte Modulseite'), findsOneWidget);
      expect(find.byKey(const ValueKey('v049-module-normal')), findsOneWidget);
      expect(find.byKey(const ValueKey('v047-information-pane')), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('v0.4.9 Tischmodus: Informationen oben, Bedienung unten', (
    tester,
  ) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([_tabletop]);
    addTearDown(features.dispose);
    int? selected;
    await mount(
      tester,
      features,
      module: 1,
      onNavigate: (value) => selected = value,
    );
    final info = tester.getRect(
      find.byKey(const ValueKey('v047-information-pane')),
    );
    final controls = tester.getRect(
      find.byKey(const ValueKey('v047-controls-pane')),
    );
    expect(info.bottom, lessThanOrEqualTo(382));
    expect(controls.top, greaterThanOrEqualTo(418));
    expect(find.text('Modul in Vorbereitung'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v049-open-dashboard')));
    await tester.pumpAndSettle();
    expect(selected, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.9 Buchmodus: Falz und Navigation werden respektiert', (
    tester,
  ) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([_book]);
    addTearDown(features.dispose);
    int? selected;
    await mount(
      tester,
      features,
      module: 3,
      onNavigate: (value) => selected = value,
    );
    final info = tester.getRect(
      find.byKey(const ValueKey('v047-information-pane')),
    );
    final controls = tester.getRect(
      find.byKey(const ValueKey('v047-controls-pane')),
    );
    expect(info.right, lessThanOrEqualTo(432));
    expect(controls.left, greaterThanOrEqualTo(468));
    await tester.tap(find.byKey(const ValueKey('v049-open-settings')));
    await tester.pumpAndSettle();
    expect(selected, 5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.9 animierter Wechsel: flach -> Flex -> flach', (
    tester,
  ) async {
    final features = ValueNotifier<List<ui.DisplayFeature>>([]);
    addTearDown(features.dispose);
    await mount(tester, features, module: 2);
    features.value = [_tabletop];
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v047-information-pane')), findsOneWidget);
    features.value = [];
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v049-module-normal')), findsOneWidget);
    expect(find.byKey(const ValueKey('v047-information-pane')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
