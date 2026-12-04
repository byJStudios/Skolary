import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/dashboard/school_overview.dart';
import 'package:schul_manager_2/features/timetable/calendar_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // SQLite setup must happen in the real async zone, *outside* testWidgets.
  // Opening the FFI database inside WidgetTester's fake-async zone can hang.
  late Directory dashboardDirectory;
  late JStudiosSchoolRepository dashboardRepository;
  setUpAll(() async {
    ffi.sqfliteFfiInit();
    dashboardDirectory = await Directory.systemTemp.createTemp(
      'v070_dashboard_',
    );
    dashboardRepository = await JStudiosSchoolRepository.open(
      tenantId: 'v070-responsive-test',
      userId: 'user',
      rootDirectory: dashboardDirectory.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
  });
  tearDownAll(() async {
    await dashboardRepository.close();
    if (await dashboardDirectory.exists()) {
      await dashboardDirectory.delete(recursive: true);
    }
  });

  test('all seven v0.7.0 locales have the essential calendar labels', () {
    for (final locale in AppSettingsController.languages) {
      for (final label in [
        'timetable',
        'fullLesson',
        'fullDay',
        'minuteRecords',
        'subjectColor',
        'templates',
      ]) {
        expect(
          JStudiosV070Strings.text(locale, label),
          isNot(label),
          reason: '$locale/$label is missing',
        );
      }
    }
  });

  testWidgets(
    'calendar opens compact glass rail and keeps navigation accessible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var selectedIndex = 2;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setLocalState) => JStudiosV040Navigation(
              titles: const [
                'Start',
                'Fächer',
                'Stundenplan',
                'Noten',
                'Zeugnis',
                'Einstellungen',
              ],
              icons: const [
                Icons.home,
                Icons.book,
                Icons.calendar_month,
                Icons.grade,
                Icons.verified,
                Icons.settings,
              ],
              selectedIndex: selectedIndex,
              onSelect: (index) => setLocalState(() => selectedIndex = index),
              onProfileTap: () {},
              profileName: 'Test',
              profileLabel: 'Profil',
              moreLabel: 'Mehr',
              content: const Center(child: Text('Kalenderbereich')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v065-rail-expand')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('v065-rail-expand')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v040-nav-0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('v040-nav-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('v065-rail-collapse')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  // v0.7.5: Dashboard uses two compact tiles per row on regular phones
  // and three columns on larger canvases. The old v0.7.0 assertion
  // (each tile > viewport - 52) describes a superseded single-column UI.
  for (final width in [360.0, 830.0]) {
    testWidgets('dashboard grid respects columns at $width dp', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1200);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final settings = AppSettingsController(storageScope: 'v070_dashboard');
      settings.language = 'de';
      addTearDown(settings.dispose);
      const user = MicrosoftUser(
        id: 'user',
        tenantId: 'v070-responsive-test',
        email: 'widget@example.invalid',
        displayName: 'Widget Test',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV060Overview(
              user: user,
              settings: settings,
              repository: dashboardRepository,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final metric = find.byKey(const ValueKey('v070-metric-Fächer'));
      expect(metric, findsOneWidget);
      // Overview ListView has 20dp horizontal padding on each side.
      // The wrap keeps a consistent 12dp gutter between tiles.
      final usableWidth = width - 40;
      final columns = usableWidth >= 1100
          ? 4
          : usableWidth >= 650
          ? 3
          : usableWidth >= 315
          ? 2
          : 1;
      final expectedTileWidth = (usableWidth - (columns - 1) * 12) / columns;
      final widthActual = tester.getSize(metric).width;
      expect(
        widthActual,
        closeTo(expectedTileWidth, 1.0),
        reason: 'Tile must occupy its responsive grid column',
      );

      // Verify actual row geometry instead of weakening the assertion
      // to an arbitrary minimum width.
      final first = find.byKey(
        const ValueKey('v070-metric-Aktueller Notenschnitt'),
      );
      final second = find.byKey(
        const ValueKey('v070-metric-Zeugnisdurchschnitt'),
      );
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      final firstPosition = tester.getTopLeft(first);
      final secondPosition = tester.getTopLeft(second);
      final thirdPosition = tester.getTopLeft(metric);
      expect(secondPosition.dx, greaterThan(firstPosition.dx));
      expect(secondPosition.dy, closeTo(firstPosition.dy, 1.0));
      if (columns == 2) {
        expect(thirdPosition.dy, greaterThan(firstPosition.dy));
        expect(thirdPosition.dx, closeTo(firstPosition.dx, 1.0));
      } else if (columns == 3) {
        expect(thirdPosition.dy, closeTo(firstPosition.dy, 1.0));
        expect(thirdPosition.dx, greaterThan(secondPosition.dx));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
