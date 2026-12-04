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

  late Directory testDirectory;
  late JStudiosSchoolRepository repository;

  // Real asynchronous filesystem work belongs outside testWidgets/FakeAsync.
  // The no-isolate SQLite factory is recommended for Flutter widget tests.
  setUpAll(() async {
    ffi.sqfliteFfiInit();
    testDirectory = await Directory.systemTemp.createTemp('v050_ui_');
    repository = await JStudiosSchoolRepository.open(
      tenantId: 'tenant-test',
      userId: 'user-test',
      rootDirectory: testDirectory.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
  });

  tearDownAll(() async {
    await repository.close();
    if (await testDirectory.exists()) {
      await testDirectory.delete(recursive: true);
    }
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('Faecher lassen sich in der neuen Oberfläche erfassen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = AppSettingsController(storageScope: 'v050_ui_test');
    // Explicit locale: AppStrings('de') does not set settings.effectiveLanguage.
    settings.language = 'de';
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV050SchoolWorkspace(
            index: 4,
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

    expect(find.byKey(const ValueKey('v050-add-subject')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('v050-add-subject')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('v050-subject-name')),
      'Wirtschaftsinformatik',
    );
    // Tap the dialog action, independently of translated button labels.
    final saveAction = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(FilledButton),
    );
    expect(saveAction, findsOneWidget);
    await tester.tap(saveAction);
    await tester.pumpAndSettle();

    expect(find.text('Wirtschaftsinformatik'), findsOneWidget);
    expect((await repository.subjects()).single.name, 'Wirtschaftsinformatik');
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
