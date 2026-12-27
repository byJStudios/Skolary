import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/domain/sync/dashboard_preferences.dart';
import 'package:schul_manager_2/data/sync/profile_sync_service.dart';

import 'v110_profile_sync_test.dart' show MemoryProfileCloud;

class WaitingCloud extends MemoryProfileCloud {
  final started = Completer<void>(), release = Completer<void>();
  @override
  Future<ProfileRemote> commit(ProfileRemote? expected, String raw) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    return super.commit(expected, raw);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryProfileCloud cloud;
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    cloud = MemoryProfileCloud();
  });
  Future<AppSettingsController> device(String id) async {
    final settings = AppSettingsController(storageScope: id);
    addTearDown(settings.dispose);
    await settings.load();
    return settings;
  }

  Future<void> sync(AppSettingsController d) =>
      d.synchronizeDashboard(cloud, 'account-a', () => true);
  const old =
      '[{"id":"actions","column":0,"row":2,"columnSpan":4,"rowSpan":3},{"id":"grades","column":0,"row":0,"columnSpan":2,"rowSpan":2}]';
  test(
    'b98 migration, offline restart, two layouts and idempotent CAS',
    () async {
      await SharedPreferencesAsync().setString(
        'schoolmanager.v02.phone.dashboard.v1.4',
        old,
      );
      final phone = await device('phone');
      expect(phone.dashboard.cards, ['grades', 'actions']);
      await phone.setHideGrades(true);
      await phone.setTheme(AppThemeMode.light);
      await phone.setGlassEnabled(false);
      await phone.setActionOrder(['subjects', 'grades', 'report']);
      final restarted = await device('phone');
      await sync(restarted);
      final desktop = await device('desktop');
      await sync(desktop);
      expect(desktop.dashboard.same(phone.dashboard), isTrue);
      expect(desktop.hideGradePreviews, isTrue);
      expect(desktop.dashboardLayouts, isEmpty);
      expect(desktop.glassEnabled, isTrue);
      expect(desktop.themeMode, AppThemeMode.oled);
      expect(restarted.dashboardLayouts[4], old);
      expect(
        (jsonDecode(cloud.current!.raw) as Map).keys,
        unorderedEquals(['schema', 'account', 'hide', 'cards', 'actions']),
      );
      await sync(desktop);
      expect(cloud.writes, 1);
    },
  );
  test(
    'independent edits merge and competing orders persist until resolved',
    () async {
      final a = await device('a'), b = await device('b');
      await sync(a);
      await sync(b);
      await a.setQuickActions(false);
      await b.setHideGrades(true);
      await sync(a);
      await sync(b);
      await sync(a);
      expect(a.hideGradePreviews, isTrue);
      expect(b.showQuickActions, isFalse);
      await a.setActionOrder(['subjects', 'grades', 'report']);
      await b.setActionOrder(['report', 'subjects', 'grades']);
      await sync(a);
      await sync(b);
      final restored = await device('b');
      expect(restored.dashboardConflict!.actions, a.dashboard.actions);
      expect(restored.dashboard.actions, b.dashboard.actions);
      await restored.resolveDashboard(false);
      await sync(restored);
      await sync(a);
      expect(a.dashboard.actions, b.dashboard.actions);
    },
  );
  test('uncertain response is reconciled without repeating a write', () async {
    final a = await device('a');
    await a.saveLayout(4, old);
    cloud.loseResponse = true;
    await expectLater(sync(a), throwsStateError);
    await sync(await device('a'));
    expect(cloud.writes, 1);
    await expectLater(
      a.synchronizeDashboard(cloud, 'foreign', () => true),
      throwsFormatException,
    );
  });
  test(
    'edits during upload survive, failed CAS never acknowledges a write',
    () async {
      final a = await device('a');
      final delayed = WaitingCloud();
      cloud = delayed;
      final flight = sync(a);
      await delayed.started.future;
      await a.setHideGrades(true);
      delayed.current = (
        version: 'other',
        raw: const DashboardPreferences().encode('account-a'),
      );
      delayed.release.complete();
      await expectLater(flight, throwsA(isA<ProfileConflict>()));
      await sync(await device('a'));
      expect(
        DashboardPreferences.decode(cloud.current!.raw, 'account-a').hide,
        isTrue,
      );
    },
  );
}
