import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/features/timetable/calendar_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late JStudiosSchoolRepository repo;
  late AppSettingsController settings;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    root = await Directory.systemTemp.createTemp('skolary_calendar_receive_');
    repo = await JStudiosSchoolRepository.open(
      tenantId: 'fixture-tenant',
      userId: 'fixture-student',
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    settings = AppSettingsController(storageScope: 'calendar-receive');
    settings.language = 'de';
  });

  tearDown(() async {
    await repo.close();
    settings.dispose();
    await root.delete(recursive: true);
  });

  testWidgets('opening a fresh web calendar does not prevent initial receive', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const user = MicrosoftUser(
      id: 'fixture-student',
      tenantId: 'fixture-tenant',
      email: 'student@example.invalid',
      displayName: 'Fixture',
    );
    final before = await repo.exportSyncTables();
    expect(JStudiosV080Snapshot(tables: before).isEmpty, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JStudiosV070Calendar(
            user: user,
            settings: settings,
            repository: repo,
            initialDate: DateTime(2026, 11, 2),
            initializeDefaultTemplateOnOpen: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('v070-calendar-day')), findsOneWidget);
    expect(await repo.exportSyncTables(), before);
    final add = find.text(JStudiosV070Strings.text('de', 'addLesson')).first;
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(await repo.exportSyncTables(), before);
    await tester.tap(add);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Speichern');
    expect(save, findsOneWidget);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final store = JStudiosV070Store(repo);
    expect((await store.templates()).length, 1);
    expect((await store.slotsOn(DateTime(2026, 11, 2))), isNotEmpty);
    expect(await repo.exportSyncTables(), isNot(before));
    expect(tester.takeException(), isNull);
  });
}
