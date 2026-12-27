import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/school/school_workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late JStudiosSchoolRepository repository;

  setUpAll(() async {
    ffi.sqfliteFfiInit();
    root = await Directory.systemTemp.createTemp('v051_ui_');
    repository = await JStudiosSchoolRepository.open(
      tenantId: 'tenant-test',
      userId: 'user-test',
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    await repository.addSubject('Wirtschaftsinformatik');
  });
  tearDownAll(() async {
    await repository.close();
    if (await root.exists()) await root.delete(recursive: true);
  });
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<void> showModule(WidgetTester tester, int index) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(520, 940);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final settings = AppSettingsController(storageScope: 'v051_test_$index');
    settings.language = 'de';
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV050SchoolWorkspace(
            index: index,
            user: const MicrosoftUser(
              id: 'user-test',
              tenantId: 'tenant-test',
              email: 'test@example.invalid',
              displayName: 'Test User',
            ),
            settings: settings,
            texts: const AppStrings('de'),
            repository: repository,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Subjects have subject controls but never grade entry', (
    tester,
  ) async {
    await showModule(tester, 4);
    expect(find.byKey(const ValueKey('v050-add-subject')), findsOneWidget);
    expect(find.byKey(const ValueKey('v050-add-grade')), findsNothing);
    expect(find.text('Wirtschaftsinformatik'), findsOneWidget);
  });

  testWidgets('Grades have grade entry but never subject creation', (
    tester,
  ) async {
    await showModule(tester, 1);
    expect(find.byKey(const ValueKey('v050-add-grade')), findsOneWidget);
    expect(find.byKey(const ValueKey('v050-add-subject')), findsNothing);
  });

  testWidgets('Report module only offers official report marks', (
    tester,
  ) async {
    await showModule(tester, 3);
    expect(find.byKey(const ValueKey('v050-add-grade')), findsNothing);
    expect(find.byKey(const ValueKey('v050-add-subject')), findsNothing);
    expect(find.byKey(const ValueKey('v051-report-edit-1')), findsOneWidget);
    final row = find.byKey(const ValueKey('report-row-1'));
    expect(
      find.descendant(of: row, matching: find.text('Wirtschaftsinformatik')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.textContaining('Ø ')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Im Zeugnisdurchschnitt berücksichtigt'),
      findsNothing,
    );
    await tester.ensureVisible(row);
    await tester.tapAt(tester.getTopLeft(row) + const Offset(24, 28));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rc4v3-report-grade-grid')),
      findsOneWidget,
    );
  });
}
