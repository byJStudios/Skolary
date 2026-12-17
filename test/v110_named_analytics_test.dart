import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_device_classification.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  test(
    'v2 metadata is lazy, bounded and survives restart; no identity in report',
    () async {
      final prefs = SharedPreferencesAsync();
      final now = DateTime.utc(2027, 1, 15);
      var enabled = false, reads = 0;
      ProductAnalyticsJournal open() => ProductAnalyticsJournal(
        accountScope: 'a' * 64,
        platform: ProductPlatform.android,
        build: 87,
        active: () => true,
        enabled: () => enabled,
        preferences: prefs,
        clock: () => now,
        random: Random(42),
        deviceProvider: () async {
          reads++;
          return 'Samsung SM-S938B';
        },
        channel: ProductChannel.public,
      );
      final journal = open();
      await journal.record(ProductMetric.opens);
      expect(reads, 0);
      expect(await prefs.getKeys(), isEmpty);
      enabled = true;
      for (var i = 0; i < 3; i++) {
        await journal.record(ProductMetric.opens);
      }
      expect(reads, 1);
      late ProductDailyReport report;
      await open().flush((r) async {
        report = r;
        return true;
      });
      expect(reads, 1);
      expect(report.counts[ProductMetric.opens], 3);
      expect(report.device, 'Samsung SM-S938B');
      expect(report.channel, ProductChannel.public);
      expect(report.toJson()['v'], 2);
      expect(
        report.toJson().keys,
        unorderedEquals([
          'v',
          'day',
          'installation',
          'platform',
          'build',
          'counts',
          'device',
          'channel',
        ]),
      );
      expect(
        ProductDailyReport.fromJson(report.toJson()).device,
        report.device,
      );
      expect(
        () => ProductDailyReport.fromJson({
          ...report.toJson(),
          'device': 'person@example.invalid',
        }),
        throwsFormatException,
      );
      expect(
        () =>
            ProductDailyReport.fromJson({...report.toJson(), 'channel': 'pwa'}),
        throwsFormatException,
      );
      const out = String.fromEnvironment('SKOLARY_NAMED_SYNTHETIC_REPORT');
      if (out.isNotEmpty) {
        File(out).writeAsStringSync(jsonEncode(report.toJson()));
      }
    },
  );
  test('browser classification strips model, version and raw UA', () {
    expect(
      classifyProductBrowser(
        'Mozilla Android 17 SM-S938B Chrome/123.0.0.0 SamsungBrowser/22.0',
      ),
      'Samsung Internet / Android',
    );
    expect(
      classifyProductBrowser('Mozilla Windows NT 10.0 Chrome/123.0 Edg/123.0'),
      'Edge / Windows',
    );
    expect(
      classifyProductBrowser('Mozilla iPhone Version/18 Safari/605.1'),
      'Safari / iPhone / iOS',
    );
  });
  test('Apple 18, 26 and 27, desktop iPad and installed mode are coarse', () {
    for (final version in ['18', '26', '27']) {
      expect(
        classifyProductBrowser(
          'Mozilla iPhone CPU iPhone OS $version AppleWebKit/605.1',
          standalone: true,
        ),
        'WebKit / iPhone / iOS / Installed',
      );
      expect(
        classifyProductBrowser(
          'Mozilla iPad CPU OS $version Version/$version Safari/605.1',
          standalone: false,
        ),
        'Safari / iPadOS / Tab',
      );
    }
    const desktop =
        'Mozilla Macintosh Intel Mac OS X AppleWebKit/605.1 Safari/605.1';
    expect(
      classifyProductBrowser(
        desktop,
        navigatorPlatform: 'MacIntel',
        maxTouchPoints: 5,
        standalone: true,
      ),
      'Safari / iPadOS / Installed',
    );
    expect(
      classifyProductBrowser(
        desktop,
        navigatorPlatform: 'MacIntel',
        maxTouchPoints: 0,
        standalone: false,
      ),
      'Safari / macOS / Tab',
    );
    expect(
      classifyProductBrowser('Mozilla Windows Chrome/145.0', standalone: true),
      'Chrome / Windows / Installed',
    );
    expect(
      classifyProductBrowser(
        'Mozilla Android 17 SM-S938B Chrome/145.0',
        standalone: false,
      ),
      'Chrome / Android / Tab',
    );
    expect(
      classifyProductBrowser('unknown', standalone: null),
      'Browser / Other',
    );
    for (final ua in [
      desktop,
      'Mozilla iPhone AppleWebKit/605.1',
      'Mozilla Android SM-S938B Chrome/145.0',
    ]) {
      final label = classifyProductBrowser(ua, standalone: true);
      expect(validProductDevice(label), isTrue);
      expect(label, isNot(contains('605.1')));
      expect(label, isNot(contains('SM-S938B')));
    }
  });
  test('named responses validate account identity and reject extra fields', () {
    const email = 'one@example.invalid',
        oid = '11111111-1111-4111-8111-111111111111';
    final account = ProductAnalyticsAccount.fromJson({
      'email': email,
      'oid': oid,
      'installations': 1,
      'opens': 3,
      'lastDay': 20833,
    });
    final row = {
      'platform': 'android',
      'device': 'Samsung SM-S938B',
      'channel': 'public',
      'build': 87,
      'lastDay': 20833,
      'counts': {for (final metric in ProductMetric.values) metric.name: 0},
    };
    final response = {
      'v': 1,
      'days': 7,
      'email': email,
      'oid': oid,
      'devices': [row],
    };
    expect(
      decodeProductAnalyticsDevices(response, account).single.device,
      'Samsung SM-S938B',
    );
    expect(
      () => decodeProductAnalyticsDevices({
        ...response,
        'oid': '22222222-2222-4222-8222-222222222222',
      }, account),
      throwsFormatException,
    );
    expect(
      () => decodeProductAnalyticsDevices({
        ...response,
        'devices': [
          {...row, 'serial': 'test'},
        ],
      }, account),
      throwsFormatException,
    );
    const a = String.fromEnvironment('SKOLARY_NAMED_SYNTHETIC_ACCOUNTS');
    const d = String.fromEnvironment('SKOLARY_NAMED_SYNTHETIC_DEVICES');
    if (a.isNotEmpty && d.isNotEmpty) {
      final accounts = decodeProductAnalyticsAccounts(
        jsonDecode(File(a).readAsStringSync()) as Map<String, dynamic>,
      );
      final selected = accounts.singleWhere((a) => a.email == email);
      final devices = decodeProductAnalyticsDevices(
        jsonDecode(File(d).readAsStringSync()) as Map<String, dynamic>,
        selected,
      );
      expect(selected.installations, 2);
      expect(devices.any((r) => r.device == 'Samsung SM-S938B'), isTrue);
      expect(devices.any((r) => r.channel == ProductChannel.pwa), isTrue);
    }
  });
}
