import 'package:schul_manager_2/features/settings/reorder_lift.dart';

import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/features/settings/navigation_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const order = [
    'overview',
    'grades',
    'calendar',
    'excuses',
    'settings',
    'assessments',
    'subjects',
    'report',
  ];
  const pins = ['overview', 'grades', 'calendar', 'excuses', 'settings'];
  const routeIds = [
    'overview',
    'grades',
    'calendar',
    'report',
    'subjects',
    'settings',
    'excuses',
    'assessments',
  ];
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test(
    'shared screenshot defaults preserve stable indices and all modules',
    () async {
      final s = AppSettingsController(storageScope: 'fresh');
      addTearDown(s.dispose);
      expect(AppSettingsController.navigationModuleIds, routeIds);
      expect(s.pinnedNavigation, pins);
      await s.load();
      expect(s.pinnedNavigation, pins);
      expect(s.orderedNavigationIds, order);
      expect(s.enabledNavigationOrder, order);
      expect(s.disabledNavigation, isEmpty);
    },
  );
  test(
    'explicit old pins, empty pins and disabled modules remain unchanged',
    () async {
      final s = AppSettingsController(storageScope: 'old');
      addTearDown(s.dispose);
      await s.setPinnedNavigation(['calendar', 'grades']);
      await s.setNavigationEnabled('report', false);
      final reopened = AppSettingsController(storageScope: 'old');
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.pinnedNavigation, ['calendar', 'grades']);
      expect(reopened.enabledNavigationOrder, [
        'calendar',
        'grades',
        'overview',
        'excuses',
        'settings',
        'assessments',
        'subjects',
      ]);
      await reopened.setPinnedNavigation([]);
      await s.load();
      expect(s.pinnedNavigation, isEmpty);
      expect(s.disabledNavigation, {'report'});
    },
  );
  testWidgets('settings list follows all eight screenshot entries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppSettingsController();
    addTearDown(s.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: JStudiosV074NavigationSettings(
              settings: s,
              ids: routeIds,
              labels: routeIds,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double y = -1;
    for (final id in order) {
      final enabled = find.byKey(ValueKey('v075-rc5-module-enabled-$id'));
      final pin = find.byKey(ValueKey('v074-navigation-pin-$id'));
      expect(tester.widget<Switch>(enabled).value, isTrue);
      expect(tester.widget<IconButton>(pin).isSelected, pins.contains(id));
      final nextY = tester.getTopLeft(enabled).dy;
      expect(nextY, greaterThan(y));
      y = nextY;
    }
  });
  testWidgets('preview, enable and pin are independent', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppSettingsController();
    addTearDown(s.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: JStudiosV074NavigationSettings(
              settings: s,
              ids: routeIds,
              labels: routeIds,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('grades'));
    await tester.pumpAndSettle();
    expect(s.pinnedNavigation.first, 'grades');
    final pin = find.byKey(const ValueKey('v074-navigation-pin-grades'));
    final enabled = find.byKey(
      const ValueKey('v075-rc5-module-enabled-grades'),
    );
    await tester.tap(enabled);
    await tester.pumpAndSettle();
    expect(s.isNavigationEnabled('grades'), isFalse);
    expect(s.pinnedNavigation.first, 'grades');
    expect(tester.widget<IconButton>(pin).onPressed, isNull);
    await tester.tap(enabled);
    await tester.pumpAndSettle();
    await tester.tap(pin);
    await tester.pumpAndSettle();
    expect(s.isNavigationEnabled('grades'), isTrue);
    expect(s.pinnedNavigation, isNot(contains('grades')));
  });
  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets('explicit handle saves priority with $kind', (tester) async {
      tester.view.physicalSize = const Size(420, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final s = AppSettingsController(storageScope: 'drag');
      addTearDown(s.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: JStudiosV074NavigationSettings(
                settings: s,
                ids: routeIds,
                labels: routeIds,
              ),
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.drag_indicator_rounded), findsNothing);
      await tester.tap(find.byKey(const ValueKey('module-sort')));
      await tester.pumpAndSettle();
      final handles = find.byIcon(Icons.drag_indicator_rounded);
      expect(handles, findsNWidgets(pins.length));
      final start = tester.getCenter(handles.first);
      final end = tester.getCenter(handles.at(1));
      final drag = await tester.startGesture(start, kind: kind);
      await tester.pump();
      await drag.moveTo(start + const Offset(0, 24));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(ReorderLift), findsOneWidget);
      for (int step = 1; step <= 8; step++) {
        await drag.moveTo(
          Offset.lerp(
            start + const Offset(0, 24),
            end + const Offset(0, 20),
            step / 8,
          )!,
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pump(const Duration(milliseconds: 350));
      await drag.up();
      await tester.pumpAndSettle();
      expect(s.pinnedNavigation.first, "grades");
      final restored = AppSettingsController(storageScope: 'drag');
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.pinnedNavigation, [
        'grades',
        'overview',
        ...pins.skip(2),
      ]);
      expect(restored.disabledNavigation, isEmpty);
    });
  }
  for (final width in [320.0, 390.0, 820.0, 1440.0]) {
    testWidgets('More retains ordered overflow at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final s = AppSettingsController();
      addTearDown(s.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: JStudiosV040Navigation(
            titles: routeIds,
            icons: List.filled(8, Icons.widgets_outlined),
            selectedIndex: 0,
            onSelect: (_) {},
            content: const SizedBox.expand(),
            onProfileTap: () {},
            profileLabel: 'Profile',
            profileName: 'Fixture',
            moreLabel: 'More',
            pinnedIndices: s.pinnedNavigation.map(routeIds.indexOf).toList(),
            enabledIndices: s.enabledNavigationOrder
                .map(routeIds.indexOf)
                .toList(),
            reduceMotion: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey(width < 600 ? 'v040-more' : 'v075-rc5-rail-more')),
      );
      await tester.pumpAndSettle();
      final rows = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((w) => w.key)
          .whereType<ValueKey<String>>()
          .map((k) => k.value)
          .where((k) => k.startsWith('v040-more-'))
          .toList();
      final expected = order
          .map(routeIds.indexOf)
          .map((i) => 'v040-more-$i')
          .where(rows.contains)
          .toList();
      expect(rows, expected);
      expect(rows, containsAll(['v040-more-7', 'v040-more-4', 'v040-more-3']));
      expect(tester.takeException(), isNull);
    });
  }
}
