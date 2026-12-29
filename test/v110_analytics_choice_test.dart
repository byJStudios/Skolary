import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_analytics_choice.dart';
import 'package:schul_manager_2/features/profile/analytics_choice_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const old = '11111111111111111111111111111111',
      next = '22222222222222222222222222222222';
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  test('pause retries after restart and resumes without an erase', () async {
    var state = const ProductAnalyticsChoice(
      available: true,
      enabled: true,
      revision: old,
    );
    var offline = false;
    final actions = <String>[];
    ProductAnalyticsChoiceController open() => ProductAnalyticsChoiceController(
      accountScope: 'a' * 64,
      active: () => true,
      foreground: () => true,
      noticeVersion: 2,
      request: (request) async {
        if (offline) throw StateError('offline');
        if (request['action'] != 'get') {
          actions.add(request['action'] as String);
          expect(request['revision'], state.revision);
          state = ProductAnalyticsChoice(
            available: true,
            enabled: request['enabled'] == true,
            revision: state.enabled ? next : old,
          );
        }
        return state;
      },
    );
    var c = open();
    await c.refresh();
    offline = true;
    await c.change(false, toggle: true);
    expect(c.permits(old), isFalse);
    c.dispose();
    offline = false;
    c = open();
    await c.refresh(initialize: true);
    expect(c.choice!.enabled, isFalse);
    await c.change(true, toggle: true);
    expect(c.permits(old), isTrue);
    expect(actions, ['toggle', 'toggle']);
    c.dispose();
  });
  test('setup default, restart, separate details and withdrawal', () async {
    var server = const ProductAnalyticsChoice(
      available: true,
      enabled: false,
      revision: null,
    );
    expect(server.setupValue, true);
    expect(
      const ProductAnalyticsChoice(
        available: false,
        enabled: false,
        revision: null,
      ).setupValue,
      isNull,
    );
    ProductAnalyticsChoiceController open(int v) =>
        ProductAnalyticsChoiceController(
          accountScope: 'b' * 64,
          active: () => true,
          foreground: () => true,
          noticeVersion: v,
          request: (r) async {
            if (r['action'] == 'initialize') {
              expect(server.revision, isNull);
              server = const ProductAnalyticsChoice(
                available: true,
                enabled: true,
                revision: old,
              );
            }
            if (r['action'] == 'set' || r['action'] == 'toggle') {
              expect(r['revision'], server.revision);
              server = ProductAnalyticsChoice(
                available: true,
                enabled: r['enabled'] == true,
                revision: r['enabled'] == true ? old : next,
              );
            }
            return server;
          },
        );
    var c = open(1);
    await c.refresh(initialize: true);
    expect(c.permits(old), true);
    c.dispose();
    c = open(2);
    await c.refresh();
    expect(c.permits(old), true);
    expect(c.detailsAllowed, false);
    await c.change(true, allowDetails: true);
    expect(c.detailsAllowed, true);
    await c.change(false);
    c.dispose();
    c = open(2);
    await c.refresh(initialize: true);
    expect(c.choice!.setupValue, false);
    expect(c.detailsAllowed, false);
    expect(c.permits(old), false);
    c.dispose();
  });
  test(
    'choice starts off; only explicit request grants; short lease fails closed',
    () async {
      final prefs = SharedPreferencesAsync();
      var now = DateTime.utc(2027, 1, 15);
      var choice = const ProductAnalyticsChoice(
        available: true,
        enabled: false,
        revision: null,
      );
      final calls = <Map<String, Object?>>[];
      final c = ProductAnalyticsChoiceController(
        accountScope: 'a' * 64,
        active: () => true,
        foreground: () => true,
        preferences: prefs,
        clock: () => now,
        request: (request) async {
          calls.add(request);
          if (request['action'] == 'set') {
            expect(request['revision'], choice.revision);
            choice = const ProductAnalyticsChoice(
              available: true,
              enabled: true,
              revision: old,
            );
          }
          return choice;
        },
      );
      addTearDown(c.dispose);
      expect(c.permits(old), isFalse);
      await c.refresh();
      expect(c.permits(old), isFalse);
      expect(calls.single, {'v': 1, 'action': 'get'});
      expect(await prefs.getKeys(), isEmpty);
      await c.change(true);
      expect(c.permits(old), isTrue);
      expect(c.permits(next), isFalse);
      now = now.add(const Duration(minutes: 11));
      expect(c.permits(old), isFalse);
      await c.refresh();
      expect(c.permits(old), isTrue);
    },
  );
  test(
    'withdrawal stops immediately, persists offline and retries after restart',
    () async {
      final prefs = SharedPreferencesAsync();
      var offline = false;
      var state = const ProductAnalyticsChoice(
        available: true,
        enabled: true,
        revision: old,
      );
      ProductAnalyticsChoiceController open() =>
          ProductAnalyticsChoiceController(
            accountScope: 'a' * 64,
            active: () => true,
            foreground: () => true,
            preferences: prefs,
            request: (request) async {
              if (offline) throw StateError('offline');
              if (request['action'] == 'toggle') {
                expect(request['enabled'], false);
                expect(request['revision'], state.revision);
                state = const ProductAnalyticsChoice(
                  available: true,
                  enabled: false,
                  revision: next,
                );
              }
              return state;
            },
          );
      final first = open();
      await first.refresh();
      expect(first.permits(old), isTrue);
      offline = true;
      await first.change(false);
      expect(first.permits(old), isFalse);
      expect(first.pendingWithdrawal, isTrue);
      first.dispose();
      final second = open();
      addTearDown(second.dispose);
      await second.refresh();
      expect(second.permits(old), isFalse);
      offline = false;
      await second.refresh();
      expect(state.enabled, isFalse);
      expect(second.pendingWithdrawal, isFalse);
      expect(second.permits(old), isFalse);
      expect(await prefs.getKeys(), isEmpty);
    },
  );
  test('new consent cannot re-upload old grant journal', () async {
    final prefs = SharedPreferencesAsync();
    final now = DateTime.utc(2027, 1, 15);
    ProductAnalyticsJournal open(String revision, int seed) =>
        ProductAnalyticsJournal(
          accountScope: 'a' * 64,
          platform: ProductPlatform.android,
          build: 88,
          active: () => true,
          enabled: () => true,
          preferences: prefs,
          clock: () => now,
          random: Random(seed),
          consentRevision: revision,
          deviceProvider: () async => 'Samsung SM-S938B',
          channel: ProductChannel.owner,
        );
    final first = open(old, 1);
    await first.record(ProductMetric.opens);
    await first.record(ProductMetric.grades);
    late ProductDailyReport previous;
    await first.flush((r) async {
      previous = r;
      return true;
    });
    await ProductAnalyticsJournal.discardAccount('a' * 64);
    final fresh = open(next, 2);
    var sends = 0;
    await fresh.flush((_) async {
      sends++;
      return true;
    });
    expect(sends, 0);
    await fresh.record(ProductMetric.opens);
    late ProductDailyReport report;
    await fresh.flush((r) async {
      report = r;
      return true;
    });
    expect(report.installation, previous.installation);
    expect(report.counts[ProductMetric.grades], 0);
    await first.discardLocal(); // stale local cleanup cannot erase a new grant
    final transport = ProductAnalyticsTransport(
      endpoint: Uri.parse(
        'https://skolary-pilot-authority.julianschmitz19.workers.dev/v1/analytics/daily',
      ),
      token: () async => 'synthetic.token.only',
      active: () => true,
      enabled: () => true,
      consentRevision: next,
      client: MockClient((req) async {
        expect(jsonDecode(req.body)['consent'], next);
        expect(jsonDecode(req.body)['counts']['grades'], 0);
        return http.Response('{"result":{"accepted":true}}', 200);
      }),
    );
    await fresh.flush((r) async {
      expect(await transport.send(r), isTrue);
      sends++;
      return true;
    });
    expect(sends, 1);
  });
  test('preference transport uses verified account endpoint, no redirects or identity in body', () async {
    final client = MockClient((req) async {
      expect(req.followRedirects, isFalse);
      expect(req.url.path, '/v1/analytics/preference');
      expect(req.headers['authorization'], 'Bearer synthetic.token.only');
      expect(jsonDecode(req.body), {'v': 1, 'action': 'get'});
      return http.Response(
        jsonEncode({
          'result': {
            'v': 1,
            'available': true,
            'enabled': false,
            'revision': null,
          },
        }),
        200,
      );
    });
    final t = ProductAnalyticsChoiceTransport(
      endpoint: Uri.parse(
        'https://skolary-pilot-authority.julianschmitz19.workers.dev/v1/analytics/preference',
      ),
      token: () async => 'synthetic.token.only',
      active: () => true,
      client: client,
    );
    expect((await t.request({'v': 1, 'action': 'get'})).enabled, isFalse);
  });
  testWidgets('voluntary disclosure does not grant on display or close', (
    tester,
  ) async {
    final prefs = SharedPreferencesAsync();
    var sets = 0;
    final c = ProductAnalyticsChoiceController(
      accountScope: 'a' * 64,
      active: () => true,
      foreground: () => true,
      preferences: prefs,
      request: (body) async {
        if (body['action'] == 'set') {
          sets++;
          return const ProductAnalyticsChoice(
            available: true,
            enabled: true,
            revision: old,
          );
        }
        return const ProductAnalyticsChoice(
          available: true,
          enabled: false,
          revision: null,
        );
      },
    );
    await c.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnalyticsChoiceDialog(controller: c, language: 'de'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(sets, 0);
    expect(c.permits(old), isFalse);
    expect(find.text('Aktivieren'), findsOneWidget);
    await tester.tap(find.text('Aktivieren'));
    await tester.pumpAndSettle();
    expect(sets, 1);
    expect(c.permits(old), isTrue);
    expect(find.text('Widerrufen'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
  testWidgets(
    'remote consent refresh updates settings without dialog or client grant',
    (tester) async {
      var state = const ProductAnalyticsChoice(
        available: true,
        enabled: false,
        revision: old,
      );
      var sets = 0;
      final controller = ProductAnalyticsChoiceController(
        accountScope: 'a' * 64,
        active: () => true,
        foreground: () => true,
        preferences: SharedPreferencesAsync(),
        request: (body) async {
          if (body['action'] == 'set') sets++;
          return state;
        },
      );
      await controller.refresh();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnalyticsSettingsTile(controller: controller, language: 'de'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('about-analytics-switch')),
            )
            .value,
        isFalse,
      );
      controller.start();
      await tester.pump();
      state = const ProductAnalyticsChoice(
        available: true,
        enabled: true,
        revision: next,
      );
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('about-analytics-switch')),
            )
            .value,
        isTrue,
      );
      expect(controller.permits(next), isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(sets, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );
}
