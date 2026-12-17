import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/product_analytics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const reportPath = String.fromEnvironment(
    'SKOLARY_SYNTHETIC_ANALYTICS_REPORT',
  );
  final now = DateTime.utc(2027, 1, 15);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'disabled collection has no persistence or transport side effects',
    () async {
      final prefs = SharedPreferencesAsync();
      final journal = ProductAnalyticsJournal(
        accountScope: 'a' * 64,
        platform: ProductPlatform.android,
        build: 85,
        active: () => true,
        enabled: () => ProductAnalyticsPolicy.productionCollectionEnabled,
        preferences: prefs,
      );
      await journal.record(ProductMetric.opens);
      await journal.flush(
        (_) async => throw StateError('unexpected transport'),
      );
      expect(await prefs.getKeys(), isEmpty);
    },
  );

  test(
    'synthetic app events survive restart, retry and account switch',
    () async {
      var enabled = true;
      final prefs = SharedPreferencesAsync();
      ProductAnalyticsJournal open(String scope) => ProductAnalyticsJournal(
        accountScope: scope,
        platform: ProductPlatform.android,
        build: 85,
        active: () => true,
        enabled: () => enabled,
        preferences: prefs,
        clock: () => now,
        random: Random(42),
      );
      final a = open('a' * 64);
      await Future.wait(List.generate(3, (_) => a.record(ProductMetric.opens)));
      await a.record(ProductMetric.calendar);
      await a.record(ProductMetric.syncOk);
      await a.record(ProductMetric.updateError);
      final reopened = open('a' * 64);
      late ProductDailyReport first;
      await reopened.flush((report) async {
        first = report;
        return false;
      });
      expect(first.counts[ProductMetric.opens], 3);
      expect(first.counts[ProductMetric.syncOk], 1);
      expect(first.counts[ProductMetric.updateError], 1);
      var foreignReports = 0;
      await open('b' * 64).flush((_) async {
        foreignReports++;
        return true;
      });
      expect(foreignReports, 0);
      expect((await prefs.getKeys()).length, 1);
      // Actual transport encodes the synthetic event totals, with no identity
      // except the bounded fixture token in the header.
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.url.path, '/v1/analytics/daily');
        expect(request.headers['authorization'], 'Bearer synthetic.token.only');
        final body = jsonDecode(request.body);
        expect(body, first.toJson());
        expect(
          body.keys,
          unorderedEquals([
            'v',
            'day',
            'installation',
            'platform',
            'build',
            'counts',
          ]),
        );
        if (reportPath.isNotEmpty) {
          File(reportPath).writeAsStringSync(request.body);
        }
        return http.Response('{"result":{"accepted":true}}', 200);
      });
      final transport = ProductAnalyticsTransport(
        endpoint: Uri.parse(
          'https://skolary-pilot-authority.julianschmitz19.workers.dev/v1/analytics/daily',
        ),
        token: () async => 'synthetic.token.only',
        active: () => true,
        enabled: () => enabled,
        client: client,
      );
      await reopened.flush(transport.send);
      await reopened.flush(transport.send);
      expect(requests, 2);
      enabled = false;
      await reopened.record(ProductMetric.absences);
      await reopened.flush(transport.send);
      expect(requests, 2);
      await reopened.discardLocal();
      expect(await prefs.getKeys(), isEmpty);
    },
  );
}
