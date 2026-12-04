import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/attendance/absences.dart';
import 'package:schul_manager_2/features/dashboard/school_overview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late JStudiosSchoolRepository repo;
  const user = MicrosoftUser(
    id: 'v060-test-user',
    tenantId: 'v060-test-tenant',
    email: 'test@example.invalid',
    displayName: 'Test User',
  );

  setUpAll(() async {
    ffi.sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('v060_ui_');
    repo = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      rootDirectory: directory.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    final subject = await repo.addSubject('Wirtschaftsinformatik');
    await repo.addGrade(
      subjectId: subject,
      gradeTenths: 17,
      weight: 1,
      kind: 'written',
      semester: '12.1',
    );
    await repo.setReportGrade(subjectId: subject, semester: '12.1', grade: 2);
    await repo.addAttendance(
      day: DateTime(2026, 11, 5),
      lessons: 3,
      status: 'pending',
      kind: 'absence',
      semester: '12.1',
    );
  });
  tearDownAll(() async {
    await repo.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );

  AppSettingsController settingsFor(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(650, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final settings = AppSettingsController(storageScope: 'v060_ui_test');
    settings.language = 'de';
    addTearDown(settings.dispose);
    return settings;
  }

  testWidgets('Overview shows actual SQLite averages and attendance', (
    tester,
  ) async {
    final settings = settingsFor(tester);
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
    expect(find.byKey(const ValueKey('v060-overview')), findsOneWidget);
    expect(find.text('1,70'), findsWidgets);
    expect(find.text('2,00'), findsOneWidget);
    expect(find.text('Wirtschaftsinformatik'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('Attendance shows stored records and an add action', (
    tester,
  ) async {
    final settings = settingsFor(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV060Absences(
            user: user,
            settings: settings,
            repository: repo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('v060-attendance-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('v060-attendance-add')), findsOneWidget);
    expect(find.textContaining('05.11.2026'), findsOneWidget);
  });
}
