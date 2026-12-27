import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/core/workspace_edit_gate.dart';

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/grade_notation.dart';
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
  test('dashboard uses canonical tendencies and rounds ties upwards', () {
    for (final (value, label) in [
      (1.0, '1'),
      (1.149, '1'),
      (1.15, '1−'),
      (1.3, '1−'),
      (1.5, '2+'),
      (1.8, '2+'),
      (1.85, '2'),
      (2.3, '2−'),
      (5.65, '6'),
      (6.0, '6'),
    ]) {
      expect(JStudiosGradeNotation.written(value), label);
    }
  });
  const fonts = String.fromEnvironment('B99_FONTS');
  if (fonts.isNotEmpty) {
    setUpAll(() async {
      for (final family in ['Roboto', 'MaterialIcons']) {
        final loader = FontLoader(family);
        for (final name
            in family == 'Roboto'
                ? ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']
                : ['materialicons-regular.otf']) {
          loader.addFont(
            Future.value(
              ByteData.sublistView(File('$fonts/$name').readAsBytesSync()),
            ),
          );
        }
        await loader.load();
      }
    });
  }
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
    var i = 0;
    for (final name in [
      'Wirtschaftsinformatik',
      'Informationswirtschaft',
      'Betriebswirtschaftslehre/Rechnungswesen',
      'Biologie',
      'Wirtschaft und Recht',
      'Kunst',
      'Musik',
      'Sport',
      'Geschichte',
      'Informatik',
      'Chemie',
      'Physik',
      'Französisch',
      'Geografie',
      'Technik',
      'Ethik',
    ].take(const int.fromEnvironment('B101_SUBJECTS'))) {
      final id = await dashboardRepository.addSubject(name);
      await dashboardRepository.addGrade(
        subjectId: id,
        gradeTenths: 12 + 2 * i++,
        weight: 1,
        kind: 'written',
        semester: '12.1',
      );
    }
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
  for (final width in [
    360.0,
    420.0,
    720.0,
    830.0,
    1040.0,
    1600.0,
    1920.0,
    2560.0,
  ]) {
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
      final boundary = GlobalKey();
      Future<void> capture(String label) async {
        if (fonts.isEmpty || ![360.0, 830.0, 1920.0].contains(width)) return;
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory('build/b101').create(recursive: true);
          await File('build/b101/$label-${width.toInt()}.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: JStudiosV060Overview(
                user: user,
                settings: settings,
                repository: dashboardRepository,
              ),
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
      final grid = usableWidth >= 1240
          ? 12
          : usableWidth >= 880
          ? 8
          : usableWidth >= 560
          ? 6
          : 4;
      final columns = grid ~/ 2;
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
      } else {
        expect(thirdPosition.dy, closeTo(firstPosition.dy, 1.0));
        expect(thirdPosition.dx, greaterThan(secondPosition.dx));
      }
      if (grid >= 8) {
        final chart = tester.getTopLeft(find.text('Noten nach Fach').first);
        final links = tester.getTopLeft(find.text('Schnellzugriff').first);
        expect(links.dx, greaterThan(chart.dx));
        expect(links.dy, closeTo(chart.dy, 1));
      }
      await capture('dashboard');
      final edit = find.byKey(const ValueKey('overview-edit'));
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await capture('dashboard-edit');
      if (width == 830) {
        const key = 6;
        final beforeDrag = tester.getTopLeft(first);
        final gesture = await tester.startGesture(
          tester.getTopLeft(first) + const Offset(55, 55),
        );
        await tester.pump();
        await gesture.moveBy(const Offset(32, 0));
        await tester.pump(const Duration(milliseconds: 80));
        await gesture.moveTo(tester.getTopLeft(second) + const Offset(55, 55));
        await tester.pump();
        expect(find.byKey(const ValueKey('grid-target')), findsOneWidget);
        final from = tester.getTopLeft(second).dx;
        await tester.pump(const Duration(milliseconds: 65));
        final during = tester.getTopLeft(second).dx;
        expect(during, lessThan(from));
        expect(during, greaterThan(beforeDrag.dx));
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.getTopLeft(second).dx, closeTo(beforeDrag.dx, 1));
        await capture('dashboard-drag');
        await gesture.up();
        await tester.pumpAndSettle();
        expect(settings.dashboardLayouts[key], isNotNull);
        expect(tester.getTopLeft(first), isNot(beforeDrag));
        await capture('dashboard-moved');
        await tester.tap(find.byIcon(Icons.restore));
        await tester.pumpAndSettle();
        final originalWidth = tester.getSize(first).width;
        final resize = await tester.startGesture(
          tester.getBottomRight(first) - const Offset(8, 8),
        );
        await tester.pump();
        await resize.moveBy(const Offset(126, 0));
        await tester.pump(const Duration(milliseconds: 200));
        await resize.up();
        await tester.pumpAndSettle();
        await capture('dashboard-resized');
        expect(tester.getSize(first).width, greaterThan(originalWidth));
        expect(tester.getRect(first).overlaps(tester.getRect(second)), isFalse);
        expect(tester.getRect(first).overlaps(tester.getRect(metric)), isFalse);
        expect(
          tester.getTopLeft(metric).dy,
          greaterThan(tester.getTopLeft(first).dy),
        );
        await tester.drag(
          find.byKey(const ValueKey('resize-average')),
          const Offset(-136, 0),
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(first).width, closeTo(originalWidth, 1));
        expect(
          tester.getTopLeft(metric).dy,
          closeTo(tester.getTopLeft(first).dy, 1),
        );
        final reopened = AppSettingsController(storageScope: 'v070_dashboard');
        await reopened.load();
        expect(reopened.dashboardLayouts[key], settings.dashboardLayouts[key]);
        reopened.dispose();
        await tester.tap(find.byIcon(Icons.restore));
        await tester.pumpAndSettle();
      }
      final chip = find.byKey(const ValueKey('remove-subjects'));
      expect(chip, findsOneWidget);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(metric, findsNothing);
      expect(settings.dashboardLayouts[grid], isNotNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
      expect(metric, findsNothing);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview-settings')));
      await tester.pumpAndSettle();
      if (width == 830 || width == 360) {
        expect(settings.autoHeightCards, {'bySubject', 'actions'});
        await tester.tap(find.text('Geschriebene Noten'));
        await tester.pumpAndSettle();
        expect(settings.decimalSubjects, isTrue);
        await capture('settings');
        for (final enabled in [false, true]) {
          for (final key in ['actions', 'bySubject']) {
            await tester.tap(find.byKey(ValueKey('auto-$key')));
            await tester.pumpAndSettle();
          }
          final read = AppSettingsController(storageScope: 'v070_dashboard');
          await read.load();
          expect(
            read.autoHeightCards,
            enabled ? {'bySubject', 'actions'} : <String>{},
          );
          read.dispose();
        }
        for (final icon in [
          Icons.format_align_center,
          Icons.format_align_left,
          Icons.format_align_right,
        ]) {
          await tester.tap(find.byIcon(icon));
          await tester.pumpAndSettle();
          expect(
            settings.metricAlignment,
            [
              Icons.format_align_left,
              Icons.format_align_center,
              Icons.format_align_right,
            ].indexOf(icon),
          );
        }
        final reloaded = AppSettingsController(storageScope: 'v070_dashboard');
        await reloaded.load();
        expect(reloaded.autoHeightCards, {'bySubject', 'actions'});
        expect(reloaded.metricAlignment, 2);
        expect(reloaded.decimalSubjects, isTrue);
        reloaded.dispose();
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview-add')));
      await tester.pumpAndSettle();
      await capture('add');
      await tester.ensureVisible(find.widgetWithText(ListTile, 'Fächer'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Fächer'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Fächer'))
            .enabled,
        isFalse,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(metric, findsOneWidget);
      if (settings.autoHeightCards.isNotEmpty) {
        for (final key in ['bySubject', 'actions']) {
          final card = find.byKey(ValueKey(key));
          final column = find
              .descendant(of: card, matching: find.byType(Column))
              .first;
          final remaining =
              tester.getSize(card).height - 32 - tester.getSize(column).height;
          expect(remaining, inInclusiveRange(0, 74));
        }
        await capture('automatic');
      }
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('b100 native shell excuses swipe opens settings', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final settings = AppSettingsController(storageScope: 'swipe')
      ..language = 'de';
    const user = MicrosoftUser(
      id: 'user',
      tenantId: 'v070-responsive-test',
      email: 'widget@example.invalid',
      displayName: 'Test',
    );
    await tester.pumpWidget(
      SchulManagerApp(
        settings: settings,
        user: user,
        overviewRepository: dashboardRepository,
        revisionOnly: true,
      ),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(ManagerHome));
    home.navigateTo(6);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-stable-6')), findsOneWidget);
    final gate = WorkspaceEditScope.maybeOf(
      tester.element(find.byKey(const ValueKey('excuse-personal-section'))),
    )!;
    expect(gate.blocksModuleSwipe, isFalse);
    await tester.timedDragFrom(
      const Offset(335, 145),
      const Offset(-220, 0),
      const Duration(milliseconds: 330),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('module-stable-5')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    settings.dispose();
  });
}
