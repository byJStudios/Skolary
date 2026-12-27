import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/shared/layout/flex_mode.dart';
import 'package:schul_manager_2/shared/layout/flex_layout.dart';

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

  test('v0.4.7 tabletop measures the real split, not half of body', () {
    final geometry = JStudiosV047PaneGeometry.resolve(
      size: const Size(900, 730),
      localFold: const Rect.fromLTWH(0, 310, 900, 0),
      posture: JStudiosFlexPosture.tabletop,
    )!;
    expect(geometry.information.bottom, lessThan(310));
    expect(geometry.controls.top, greaterThan(310));
    expect(geometry.controls.bottom, 718);
  });

  test('v0.4.7 book subtracts the navigation rail', () {
    final geometry = JStudiosV047PaneGeometry.resolve(
      size: const Size(780, 730),
      localFold: const Rect.fromLTWH(326, 0, 0, 730),
      posture: JStudiosFlexPosture.book,
    )!;
    expect(geometry.information.right, lessThan(326));
    expect(geometry.controls.left, greaterThan(326));
  });

  test('v0.4.7 small areas degrade safely', () {
    final geometry = JStudiosV047PaneGeometry.resolve(
      size: const Size(180, 150),
      localFold: const Rect.fromLTWH(0, 60, 180, 0),
      posture: JStudiosFlexPosture.tabletop,
    );
    expect(geometry, isNull);
  });

  Future<void> mount(
    WidgetTester tester,
    List<ui.DisplayFeature> features, {
    double railWidth = 120,
    ValueChanged<int>? onNavigate,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettingsController(storageScope: 'v047-test');
    await settings.load();
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(displayFeatures: features),
            child: Scaffold(
              appBar: AppBar(title: const Text('Header')),
              body: Row(
                children: [
                  SizedBox(width: railWidth, child: const Text('Navigation')),
                  Expanded(
                    child: JStudiosV047FlexDashboard(
                      settings: settings,
                      texts: const AppStrings('de'),
                      onNavigate: onNavigate ?? (_) {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('v0.4.7 book avoids the physical hinge after the rail', (
    tester,
  ) async {
    int? destination;
    await mount(
      tester,
      const [_book],
      onNavigate: (index) {
        destination = index;
      },
    );
    final primary = tester.getRect(
      find.byKey(const ValueKey('v047-information-pane')),
    );
    final controls = tester.getRect(
      find.byKey(const ValueKey('v047-controls-pane')),
    );
    expect(primary.right, lessThan(450));
    expect(controls.left, greaterThan(450));
    await tester.tap(find.byKey(const ValueKey('v047-open-grades')));
    await tester.pumpAndSettle();
    expect(destination, 1);
    await tester.tap(find.byKey(const ValueKey('v047-open-excuses')));
    await tester.pumpAndSettle();
    expect(destination, 6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.7 tabletop avoids the physical hinge after the header', (
    tester,
  ) async {
    await mount(tester, const [_tabletop]);
    final primary = tester.getRect(
      find.byKey(const ValueKey('v047-information-pane')),
    );
    final controls = tester.getRect(
      find.byKey(const ValueKey('v047-controls-pane')),
    );
    expect(primary.bottom, lessThan(400));
    expect(controls.top, greaterThan(400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('v0.4.7 flat display keeps the normal dashboard', (tester) async {
    await mount(tester, const []);
    expect(find.byKey(const ValueKey('v041-dashboard-scroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('v047-information-pane')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
