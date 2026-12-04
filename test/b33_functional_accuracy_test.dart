import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/app_version.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/school/school_workspace.dart';
import 'package:schul_manager_2/features/dashboard/school_overview.dart';
import 'package:schul_manager_2/features/timetable/calendar_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late JStudiosSchoolRepository repo;
  late AppSettingsController settings;
  const user = MicrosoftUser(
    id: 'b33-test',
    tenantId: 'test-tenant',
    email: 'test@example.invalid',
    displayName: 'Test',
  );

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    root = await Directory.systemTemp.createTemp('jstudios_b33_');
    repo = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    settings = AppSettingsController(storageScope: 'b33-test');
    settings.language = 'de';
  });
  tearDown(() async {
    await repo.close();
    settings.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  void viewport(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  test('central release metadata agrees with pubspec', () {
    final yaml = File('pubspec.yaml').readAsStringSync();
    expect(
      RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(yaml)?.group(1),
      JStudiosAppVersion.packageVersion,
    );
  });

  testWidgets('grade overview and workspace agree for unequal subject counts', (
    tester,
  ) async {
    viewport(tester, const Size(650, 1100));
    await tester.runAsync(() async {
      final a = await repo.addSubject('Test A');
      final b = await repo.addSubject('Test B');
      for (final grade in [(a, 10), (a, 10), (b, 40)]) {
        await repo.addGrade(
          subjectId: grade.$1,
          gradeTenths: grade.$2,
          weight: 1,
          kind: 'written',
          semester: '12.1',
        );
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV060Overview(
            user: user,
            settings: settings,
            repository: repo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2,00'), findsOneWidget);
    expect(find.text('2,50'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV050SchoolWorkspace(
            index: 1,
            user: user,
            settings: settings,
            texts: const AppStrings('de'),
            repository: repo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2,00'), findsOneWidget);
    expect(find.textContaining('Noch keine Synchronisierung'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'full day includes lessons after lunch on unsorted date override',
    (tester) async {
      viewport(tester, const Size(1000, 1100));
      final day = DateTime(2026, 11, 25);
      final store = JStudiosV070Store(repo);
      await tester.runAsync(() async {
        final subject = await repo.addSubject('Test subject');
        await store.ensureDefaultTemplate();
        await store.saveDay(day, [
          JStudiosV070Slot(
            id: 'c',
            startMinute: 700,
            endMinute: 790,
            subjectId: subject,
          ),
          JStudiosV070Slot(
            id: 'a',
            startMinute: 515,
            endMinute: 560,
            subjectId: subject,
          ),
          JStudiosV070Slot(
            id: 'd',
            startMinute: 800,
            endMinute: 890,
            subjectId: subject,
          ),
          JStudiosV070Slot(
            id: 'b',
            startMinute: 580,
            endMinute: 670,
            subjectId: subject,
          ),
        ]);
        await store.saveDay(day.add(const Duration(days: 1)), [
          JStudiosV070Slot(
            id: 'next',
            startMinute: 470,
            endMinute: 560,
            subjectId: subject,
          ),
        ]);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV070Calendar(
              user: user,
              settings: settings,
              repository: repo,
              initialDate: day,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fehlzeit erfassen').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Ganzer Schultag'));
      await tester.pumpAndSettle();
      expect(find.textContaining('315 min'), findsOneWidget);
      expect(find.textContaining('60 Minuten außerhalb'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Uhrzeit eingeben'));
      await tester.pumpAndSettle();
      expect(find.textContaining('25.11.2026 · 08:35–14:50'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Ganzer Schultag'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Speichern'));
      await tester.pumpAndSettle();
      final records = await tester.runAsync(() => store.timedAbsences());
      expect(records!.single.fromMinute, 515);
      expect(records.single.toMinute, 890);
      expect(
        records.single.covered.fold<int>(
          0,
          (n, r) => n + r.endMinute - r.startMinute,
        ),
        315,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('rail header only reserves width while expand button is shown', (
    tester,
  ) async {
    viewport(tester, const Size(900, 800));
    final rail = ValueNotifier<bool>(false);
    addTearDown(rail.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosV040Navigation(
          titles: const [
            'Start',
            'Noten',
            'Plan',
            'Zeugnis',
            'Fächer',
            'Einstellungen',
          ],
          icons: const [
            Icons.home,
            Icons.grade,
            Icons.calendar_month,
            Icons.school,
            Icons.book,
            Icons.settings,
          ],
          selectedIndex: 0,
          onSelect: (_) {},
          content: const SizedBox.expand(),
          onProfileTap: () {},
          profileLabel: 'Profil',
          profileName: 'Test',
          moreLabel: 'Mehr',
          railCollapseController: rail,
          showDeveloperBadge: true,
          reduceMotion: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final header = find.byType(AppBar);
    expect(tester.widget<AppBar>(header).leadingWidth, 0);
    expect(find.text(JStudiosAppVersion.badge), findsOneWidget);
    rail.value = true;
    await tester.pumpAndSettle();
    expect(tester.widget<AppBar>(header).leadingWidth, 62);
    expect(
      find.byKey(const ValueKey('v075-b22-appbar-rail-expand')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('v075-b22-appbar-rail-expand')));
    await tester.pumpAndSettle();
    expect(tester.widget<AppBar>(header).leadingWidth, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
