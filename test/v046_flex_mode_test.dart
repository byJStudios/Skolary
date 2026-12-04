import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/shared/layout/flex_mode.dart';

const _flat = ui.DisplayFeature(
  bounds: Rect.fromLTWH(400, 0, 0, 800),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureFlat,
);
const _tabletop = ui.DisplayFeature(
  bounds: Rect.fromLTWH(0, 360, 900, 0),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureHalfOpened,
);
const _book = ui.DisplayFeature(
  bounds: Rect.fromLTWH(440, 0, 0, 800),
  type: ui.DisplayFeatureType.fold,
  state: ui.DisplayFeatureState.postureHalfOpened,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('v0.4.6 detects real postures, ignores flat folds and cutouts', () {
    expect(JStudiosV046Posture.detect(const []), JStudiosFlexPosture.normal);
    expect(
      JStudiosV046Posture.detect(const [_flat]),
      JStudiosFlexPosture.normal,
    );
    expect(
      JStudiosV046Posture.detect(const [_tabletop]),
      JStudiosFlexPosture.tabletop,
    );
    expect(JStudiosV046Posture.detect(const [_book]), JStudiosFlexPosture.book);
    expect(JStudiosV046Posture.hasFlatFold(const [_flat]), true);
  });

  Future<void> mount(
    WidgetTester tester,
    List<ui.DisplayFeature> features, {
    ValueChanged<int>? onNavigate,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final settings = AppSettingsController(storageScope: 'v046-test');
    await settings.load();
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(displayFeatures: features),
              child: JStudiosV046FlexDashboard(
                settings: settings,
                texts: const AppStrings('de'),
                onNavigate: onNavigate ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('v0.4.6 normal device retains existing dashboard', (
    tester,
  ) async {
    await mount(tester, const [_flat]);
    expect(find.byKey(const ValueKey('v041-dashboard-scroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('v046-flex-tabletop')), findsNothing);
    expect(find.byKey(const ValueKey('v046-flex-book')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.6 tabletop has separated scrollable panels', (
    tester,
  ) async {
    await mount(tester, const [_tabletop]);
    expect(find.byKey(const ValueKey('v046-flex-tabletop')), findsOneWidget);
    expect(find.byKey(const ValueKey('v046-summary-pane')), findsOneWidget);
    expect(find.byKey(const ValueKey('v046-actions-pane')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.6 book posture has side-by-side controls', (tester) async {
    int? tapped;
    await mount(tester, const [_book], onNavigate: (value) => tapped = value);
    expect(find.byKey(const ValueKey('v046-flex-book')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('v046-open-grades')));
    await tester.pumpAndSettle();
    expect(tapped, 1);
    expect(tester.takeException(), isNull);
  });
}
