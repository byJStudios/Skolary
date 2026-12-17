import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/product_analytics_choice.dart';
import 'package:schul_manager_2/core/product_analytics.dart';

const _account =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _revision = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _choice = ProductAnalyticsChoice(
  available: true,
  enabled: true,
  revision: _revision,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('a failed preference read retries without user interaction', (
    tester,
  ) async {
    var reads = 0;
    final actions = <Object?>[];
    final prefs = SharedPreferencesAsync();
    expect(
      await prefs.getBool('jstudios.product.analytics.withdraw.$_account'),
      isNull,
    );
    final controller = ProductAnalyticsChoiceController(
      accountScope: _account,
      active: () => true,
      foreground: () => true,
      noticeVersion: 2,
      preferences: prefs,
      request: (request) async {
        reads++;
        actions.add(request['action']);
        if (reads == 1) throw StateError('synthetic transient failure');
        return _choice;
      },
    );
    try {
      controller.start();
      await tester.pump();
      expect(controller.unavailable, isTrue);
      expect(controller.permits(_revision), isFalse);
      await tester.pump(const Duration(seconds: 29));
      expect(reads, 1);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(reads, 2);
      expect(controller.unavailable, isFalse);
      expect(controller.permits(_revision), isTrue);
      expect(actions, ['get', 'get']);
    } finally {
      controller.dispose();
    }
  });

  testWidgets('automatic retry does not run in background', (tester) async {
    var visible = true;
    var reads = 0;
    final actions = <Object?>[];
    final prefs = SharedPreferencesAsync();
    expect(
      await prefs.getBool('jstudios.product.analytics.withdraw.$_account'),
      isNull,
    );
    final controller = ProductAnalyticsChoiceController(
      accountScope: _account,
      active: () => true,
      foreground: () => visible,
      noticeVersion: 2,
      preferences: prefs,
      request: (request) async {
        reads++;
        actions.add(request['action']);
        if (reads == 1) throw StateError('synthetic failure');
        return _choice;
      },
    );
    try {
      controller.start();
      await tester.pump();
      expect(controller.permits(_revision), isFalse);
      visible = false;
      await tester.pump(const Duration(seconds: 30));
      expect(reads, 1);
      visible = true;
      // The authenticated workspace calls refresh on lifecycle resume.
      await controller.refresh();
      expect(reads, 2);
      expect(controller.permits(_revision), isTrue);
      expect(actions, ['get', 'get']);
    } finally {
      controller.dispose();
    }
  });

  test('new UTC day reports activity without inventing app openings', () async {
    var now = DateTime.utc(2026, 12, 16, 23, 59);
    var enabled = true;
    final journal = ProductAnalyticsJournal(
      accountScope: _account,
      platform: ProductPlatform.android,
      build: 91,
      active: () => true,
      enabled: () => enabled,
      consentRevision: _revision,
      preferences: SharedPreferencesAsync(),
      clock: () => now,
    );
    await journal.record(ProductMetric.opens);
    now = now.add(const Duration(minutes: 2));
    await journal.ensureDay();
    await journal.ensureDay();
    final reports = <ProductDailyReport>[];
    await journal.flush((report) async {
      reports.add(report);
      return true;
    });
    expect(reports.length, 2);
    expect(reports.first.day, analyticsUtcDay(now));
    expect(reports.first.counts.values.every((count) => count == 0), isTrue);
    expect(reports.last.counts[ProductMetric.opens], 1);
    expect(reports.first.installation, reports.last.installation);
    enabled = false;
    now = now.add(const Duration(days: 1));
    await journal.ensureDay();
    await journal.flush((_) async => throw StateError('Disabled report'));
  });
}
