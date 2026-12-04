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

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    root = await Directory.systemTemp.createTemp('jstudios_v072_day_');
    repo = await JStudiosSchoolRepository.open(
      tenantId: 'test-tenant',
      userId: 'test-user',
      rootDirectory: root.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    settings = AppSettingsController(storageScope: 'v072-day');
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

  testWidgets('cover exposes five days and compact empty lesson editors', (
    tester,
  ) async {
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
    for (var i = 0; i < 5; i++) {
      expect(find.byKey(ValueKey('v072-cover-day-$i')), findsOneWidget);
    }
    final emptySlot = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('v072-empty-'),
    );
    expect(emptySlot, findsWidgets);
    expect(tester.getSize(emptySlot.first).height, lessThanOrEqualTo(48));
    await tester.tap(find.byKey(const ValueKey('v072-cover-next')));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.textContaining('Dienstag'), findsWidgets);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(seconds: 45)));
}
