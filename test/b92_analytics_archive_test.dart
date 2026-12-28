import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_analytics_archive.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';

import 'signature_v3_graph_transport_test.dart' show GraphFixture, identity;

const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const oid = '11111111-1111-4111-8111-111111111111';
String hex(List<int> b) =>
    b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();

Future<({AnalyticsArchiveDay day, Map<String, dynamic> keys})> fixture(
  int day,
) async {
  final keyBytes = List<int>.generate(32, (i) => i);
  final key = SecretKey(keyBytes);
  final report = {
    'installation': 'b' * 64,
    'platform': 'android',
    'build': 92,
    'device': 'Synthetic Android',
    'channel': 'owner',
    for (final metric in ProductMetric.values)
      metric.name: metric == ProductMetric.opens ? 3 : 0,
  };
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(
      jsonEncode({
        'v': 1,
        'day': day,
        'email': 'fixture@example.invalid',
        'oid': oid,
        'reports': [report],
      }),
    ),
    secretKey: key,
    aad: utf8.encode(jsonEncode(['skolary-analytics-archive-v1', day, id])),
  );
  key.destroy();
  return (
    day: AnalyticsArchiveDay.decode(
      jsonEncode({
        'v': 1,
        'day': day,
        'blocks': [
          {
            'id': id,
            'nonce': hex(box.nonce),
            'ciphertext': hex([...box.cipherText, ...box.mac.bytes]),
          },
        ],
      }),
      day,
    ),
    keys: {
      'v': 1,
      'day': day,
      'keys': [
        {'id': id, 'secret': hex(keyBytes)},
      ],
    },
  );
}

class FakeCloud implements AnalyticsArchiveCloud {
  final files = <int, AnalyticsArchiveDay>{};
  int creates = 0, removals = 0, closes = 0;
  @override
  Future<Set<int>> listDays() async => files.keys.toSet();
  @override
  Future<AnalyticsArchiveDay?> read(int day) async => files[day];
  @override
  Future<AnalyticsArchiveDay> create(AnalyticsArchiveDay day) async {
    creates++;
    return files.putIfAbsent(day.day, () => day);
  }

  @override
  Future<void> remove(int day) async {
    removals++;
    files.remove(day);
  }

  @override
  void close() {
    closes++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test(
    'encrypted daily archive verifies and revoked key does not decrypt',
    () async {
      final sample = await fixture(20800);
      expect(sample.day.raw, isNot(contains('fixture@example.invalid')));
      expect(await sample.day.verify(sample.keys), (accounts: 1, reports: 1));
      expect(await sample.day.verify({'v': 1, 'day': 20800, 'keys': []}), (
        accounts: 0,
        reports: 0,
      ));
      final raw = jsonDecode(sample.day.raw) as Map;
      final block = (raw['blocks'] as List).single as Map;
      final cipher = block['ciphertext'] as String;
      block['ciphertext'] =
          (cipher.startsWith('0') ? '1' : '0') + cipher.substring(1);
      final altered = AnalyticsArchiveDay.decode(jsonEncode(raw), 20800);
      await expectLater(altered.verify(sample.keys), throwsA(anything));
      expect(
        () => AnalyticsArchiveDay.decode(sample.day.raw, 20801),
        throwsFormatException,
      );
    },
  );
  test('weekly owner sync creates once, verifies readback and preserves ciphertext without counting revoked days', () async {
    final today = analyticsUtcDay(DateTime.now()), day = today - 2;
    final sample = await fixture(day), cloud = FakeCloud();
    var granted = true, issued = false;
    AnalyticsArchiveStatus status() => AnalyticsArchiveStatus(
      enabled: true,
      today: today,
      availableDays: granted ? {day} : {},
      keyDays: granted && issued ? {day} : {},
      grants: {},
    );
    final sync = OwnerAnalyticsArchiveSync(
      accountScope: 'a' * 64,
      active: () => true,
      fetchStatus: () async => status(),
      fetchDay: (_) async {
        issued = true;
        return sample.day;
      },
      fetchKeys: (_) async =>
          granted ? sample.keys : {'v': 1, 'day': day, 'keys': []},
      openCloud: () async => cloud,
    );
    addTearDown(sync.dispose);
    await sync.sync(force: true);
    expect(sync.failed, isFalse);
    expect(sync.savedDays, 1);
    expect(sync.pendingDays, 0);
    expect(cloud.creates, 1);
    expect(sync.lastVerification, (accounts: 1, reports: 1));
    await sync.sync(force: true);
    expect(cloud.creates, 1);
    final raw = utf8.decode((await sync.download())!);
    expect(
      jsonDecode(raw)['days'].single['accounts'].single['reports'],
      hasLength(1),
    );
    expect(raw, isNot(contains('secret')));
    expect(raw, isNot(contains('ciphertext')));
    granted = false;
    expect(await sync.download(), isNull);
    await sync.sync(force: true);
    expect(cloud.removals, 0);
    expect(sync.lastVerification, isNull);
    expect(sync.missingDays, 1);
    expect(sync.savedDays, 0);
    expect(cloud.files.keys, contains(day));
  });
  test('session loss prevents archive upload after remote export', () async {
    final today = analyticsUtcDay(DateTime.now()), day = today - 2;
    final sample = await fixture(day), cloud = FakeCloud();
    var active = true;
    final sync = OwnerAnalyticsArchiveSync(
      accountScope: 'b' * 64,
      active: () => active,
      fetchStatus: () async => AnalyticsArchiveStatus(
        enabled: true,
        today: today,
        availableDays: {day},
        keyDays: {},
        grants: {},
      ),
      fetchDay: (_) async {
        active = false;
        return sample.day;
      },
      fetchKeys: (_) async => sample.keys,
      openCloud: () async => cloud,
    );
    addTearDown(sync.dispose);
    await sync.sync(force: true);
    expect(cloud.creates, 0);
    expect(cloud.closes, 1);
  });
  test('archive status refuses unbounded and duplicate date lists', () {
    final now = DateTime.utc(2027, 1, 1), today = analyticsUtcDay(now);
    final raw = {
      'v': 1,
      'enabled': true,
      'today': today,
      'availableDays': [today - 2],
      'keyDays': [today - 300],
      'grants': [
        {'oid': oid, 'revision': id, 'firstDay': today - 10},
      ],
    };
    expect(AnalyticsArchiveStatus.fromJson(raw, now).grants[oid], id);
    expect(
      () => AnalyticsArchiveStatus.fromJson({
        ...raw,
        'availableDays': [today - 2, today - 2],
      }, now),
      throwsFormatException,
    );
    expect(
      () => AnalyticsArchiveStatus.fromJson({
        ...raw,
        'keyDays': [today - 365],
      }, now),
      throwsFormatException,
    );
    expect(
      () => AnalyticsArchiveStatus.fromJson({...raw, 'enabled': false}, now),
      throwsFormatException,
    );
  });
  test(
    'owner archive Graph namespace creates once and deletes only verified file',
    () async {
      final sample = await fixture(20800),
          f = GraphFixture(name: 'skolary-analytics-archive-v1-20800.json');
      final t = OwnerAnalyticsArchiveGraph(
        identity: identity,
        client: f.client,
        tokenProvider: () async => 'synthetic-only',
        active: () => f.active,
      );
      addTearDown(t.close);
      expect(await t.listDays(), isEmpty);
      expect((await t.create(sample.day)).raw, sample.day.raw);
      expect(await t.listDays(), {20800});
      expect((await t.read(20800))!.raw, sample.day.raw);
      final second = await fixture(20800);
      expect((await t.create(second.day)).raw, sample.day.raw);
      expect(f.writes, 1);
      await t.remove(20800);
      expect(f.deletes, 1);
      expect(await t.listDays(), isEmpty);
    },
  );
  test('foreign Graph owner cannot write archive', () async {
    final sample = await fixture(20800),
        f = GraphFixture(name: 'skolary-analytics-archive-v1-20800.json')
          ..user = 'wrong';
    final t = OwnerAnalyticsArchiveGraph(
      identity: identity,
      client: f.client,
      tokenProvider: () async => 'synthetic-only',
      active: () => f.active,
    );
    addTearDown(t.close);
    await expectLater(t.create(sample.day), throwsStateError);
    expect(f.writes, 0);
  });
  const external = String.fromEnvironment('SKOLARY_SYNTHETIC_ARCHIVE_FIXTURE');
  if (external.isNotEmpty) {
    test(
      'actual authority encrypted export is readable by Dart client',
      () async {
        final raw = jsonDecode(await File(external).readAsString()) as Map;
        final status = raw['status'] as Map,
            day = (raw['encrypted'] as Map)['day'] as int;
        final parsed = AnalyticsArchiveStatus.fromJson(
          status,
          DateTime.fromMillisecondsSinceEpoch(
            (status['today'] as int) * 86400000,
            isUtc: true,
          ),
        );
        expect(parsed.availableDays, {day});
        final file = AnalyticsArchiveDay.decode(
          jsonEncode(raw['encrypted']),
          day,
        );
        expect(await file.verify(raw['keyset']), (accounts: 2, reports: 3));
      },
    );
  }
}
