import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/timetable/calendar_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory root;
  late JStudiosSchoolRepository repo;
  late AppSettingsController settings;

  // Open outside the fake-async widget body: prevents SQLite test deadlocks.
  setUp(() async {
    // Test-only in-memory settings backend. No device preferences are touched.
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    root = await Directory.systemTemp.createTemp('jstudios_v071_sheet_');
    repo = await JStudiosSchoolRepository.open(
      tenantId: 'test-tenant',
      userId: 'test-user',
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    settings = AppSettingsController(storageScope: 'v071-sheet');
    settings.language = 'de';
    await JStudiosV070Store(repo).ensureDefaultTemplate();
  });

  tearDown(() async {
    await repo.close();
    settings.dispose();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  testWidgets(
    'swipe-dismiss of lesson editor leaves no inherited dependencies',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 950);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const user = MicrosoftUser(
        id: 'test-user',
        tenantId: 'test-tenant',
        email: 'dev@example.invalid',
        displayName: 'Local test',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV070Calendar(
              user: user,
              settings: settings,
              repository: repo,
              initialDate: DateTime(2026, 11, 2),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      final editButton = find.byIcon(Icons.edit_outlined).first;
      expect(editButton, findsOneWidget);
      await tester.tap(editButton);
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.text('Stunde bearbeiten'), findsOneWidget);
      final handle = find.byType(BottomSheet);
      expect(handle, findsOneWidget);
      final top = tester.getTopLeft(handle) + const Offset(30, 14);
      await tester.timedDragFrom(
        top,
        const Offset(0, 680),
        const Duration(milliseconds: 350),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.text('Stunde bearbeiten'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
