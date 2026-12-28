import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'product_analytics.dart';

const _domain = 'skolary-analytics-archive-v1';
const analyticsArchiveMaxBytes = 2 * 1024 * 1024;
bool _hex(Object? value, int length) =>
    value is String &&
    value.length == length &&
    RegExp(r'^[0-9a-f]+$').hasMatch(value);
bool _oid(Object? value) =>
    value is String &&
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        .hasMatch(value);
Uint8List _bytes(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);
Map _map(Object? raw, Set<String> fields) {
  if (raw is! Map ||
      raw.length != fields.length ||
      !fields.every(raw.containsKey)) {
    throw const FormatException('Analytics archive schema');
  }
  return raw;
}

final class AnalyticsArchiveStatus {
  const AnalyticsArchiveStatus({
    required this.enabled,
    required this.today,
    required this.availableDays,
    required this.keyDays,
    required this.grants,
  });
  final bool enabled;
  final int today;
  final Set<int> availableDays, keyDays;
  final Map<String, String> grants;

  factory AnalyticsArchiveStatus.fromJson(Object? raw, DateTime now) {
    final m = _map(raw, {
      'v',
      'enabled',
      'today',
      'availableDays',
      'keyDays',
      'grants',
    });
    final day = m['today'];
    if (m['v'] != 1 ||
        m['enabled'] is! bool ||
        day is! int ||
        (day - analyticsUtcDay(now)).abs() > 1) {
      throw const FormatException('Analytics archive status');
    }
    Set<int> days(Object? value, int age) {
      if (value is! List || value.length > age) {
        throw const FormatException('Analytics archive dates');
      }
      final result = <int>{};
      for (final n in value) {
        if (n is! int || n < day - age + 1 || n > day - 2 || !result.add(n)) {
          throw const FormatException('Analytics archive date');
        }
      }
      return Set.unmodifiable(result);
    }

    final available = days(m['availableDays'], 90),
        keys = days(m['keyDays'], 365);
    final rawGrants = m['grants'];
    if (rawGrants is! List || rawGrants.length > 100) {
      throw const FormatException('Analytics archive grants');
    }
    final grants = <String, String>{};
    for (final item in rawGrants) {
      final g = _map(item, {'oid', 'revision', 'firstDay'});
      final oid = g['oid'], revision = g['revision'], first = g['firstDay'];
      if (!_oid(oid) ||
          !_hex(revision, 32) ||
          first is! int ||
          first < 0 ||
          first > day + 1 ||
          grants.containsKey(oid)) {
        throw const FormatException('Analytics archive grant');
      }
      grants[oid as String] = revision as String;
    }
    if (m['enabled'] == false &&
        (grants.isNotEmpty || available.isNotEmpty || keys.isNotEmpty)) {
      throw const FormatException('Disabled analytics archive');
    }
    return AnalyticsArchiveStatus(
      enabled: m['enabled'] as bool,
      today: day,
      availableDays: available,
      keyDays: keys,
      grants: Map.unmodifiable(grants),
    );
  }
}

final class AnalyticsArchiveDay {
  AnalyticsArchiveDay._(this.day, this.raw, this._blocks);
  final int day;
  final String raw;
  final Map<String, ({String nonce, String ciphertext})> _blocks;

  factory AnalyticsArchiveDay.decode(String raw, int expectedDay) {
    if (raw.isEmpty || utf8.encode(raw).length > analyticsArchiveMaxBytes) {
      throw const FormatException('Analytics archive size');
    }
    final m = _map(jsonDecode(raw), {'v', 'day', 'blocks'});
    final list = m['blocks'];
    if (m['v'] != 1 ||
        m['day'] != expectedDay ||
        list is! List ||
        list.length > 100) {
      throw const FormatException('Analytics archive day');
    }
    final blocks = <String, ({String nonce, String ciphertext})>{};
    for (final item in list) {
      final b = _map(item, {'id', 'nonce', 'ciphertext'});
      final id = b['id'], nonce = b['nonce'], cipher = b['ciphertext'];
      if (!_hex(id, 32) ||
          !_hex(nonce, 24) ||
          cipher is! String ||
          cipher.length < 34 ||
          cipher.length > 128 * 1024 ||
          cipher.length.isOdd ||
          !_hex(cipher, cipher.length) ||
          blocks.containsKey(id)) {
        throw const FormatException('Analytics archive block');
      }
      blocks[id as String] = (nonce: nonce as String, ciphertext: cipher);
    }
    return AnalyticsArchiveDay._(expectedDay, raw, Map.unmodifiable(blocks));
  }

  bool get empty => _blocks.isEmpty;

  /// Decrypt only currently authorized blocks, in memory. Do not retain
  /// keys, identities, or decrypted rows in preferences, logs or OneDrive.
  Future<({int accounts, int reports})> verify(
    Object? keyResponse, {
    List<Map<String, Object?>>? output,
  }) async {
    final m = _map(keyResponse, {'v', 'day', 'keys'});
    final list = m['keys'];
    if (m['v'] != 1 || m['day'] != day || list is! List || list.length > 100) {
      throw const FormatException('Analytics archive keys');
    }
    final seen = <String>{}, accounts = <String>{};
    var reports = 0;
    for (final item in list) {
      final k = _map(item, {'id', 'secret'});
      final id = k['id'], secret = k['secret'];
      if (!_hex(id, 32) || !_hex(secret, 64) || !seen.add(id as String)) {
        throw const FormatException('Analytics archive key');
      }
      final block = _blocks[id];
      if (block == null) throw const FormatException('Missing archive block');
      final key = SecretKey(_bytes(secret as String));
      try {
        final cipher = _bytes(block.ciphertext);
        final clear = await AesGcm.with256bits().decrypt(
          SecretBox(
            cipher.sublist(0, cipher.length - 16),
            nonce: _bytes(block.nonce),
            mac: Mac(cipher.sublist(cipher.length - 16)),
          ),
          secretKey: key,
          aad: utf8.encode(jsonEncode([_domain, day, id])),
        );
        try {
          final p = _map(jsonDecode(utf8.decode(clear)), {
            'v',
            'day',
            'email',
            'oid',
            'reports',
          });
          final email = p['email'], oid = p['oid'], rows = p['reports'];
          if (p['v'] != 1 ||
              p['day'] != day ||
              email is! String ||
              email.length > 254 ||
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
              !_oid(oid) ||
              !accounts.add(oid as String) ||
              rows is! List ||
              rows.isEmpty ||
              rows.length > 24) {
            throw const FormatException('Analytics archive payload');
          }
          final rowKeys = <String>{};
          for (final row in rows) {
            final r = _map(row, {
              'installation',
              'platform',
              'build',
              'device',
              'channel',
              for (final metric in ProductMetric.values) metric.name,
            });
            final platform = r['platform'], build = r['build'];
            if (!_hex(r['installation'], 64) ||
                !['android', 'windows', 'web'].contains(platform) ||
                build is! int ||
                build < 1 ||
                build > 999999 ||
                r['device'] is! String ||
                !(r['device'] == '' ||
                    validProductDevice(r['device'] as String)) ||
                r['channel'] is! String ||
                !(r['channel'] == '' ||
                    validProductChannel(
                      ProductPlatform.values.byName(platform as String),
                      ProductChannel.values.byName(r['channel'] as String),
                    )) ||
                !rowKeys.add(
                  jsonEncode([r['installation'], platform, build]),
                ) ||
                ProductMetric.values.any(
                  (metric) =>
                      r[metric.name] is! int ||
                      (r[metric.name] as int) < 0 ||
                      (r[metric.name] as int) > 1000,
                )) {
              throw const FormatException('Analytics archive report');
            }
          }
          output?.add({'email': email, 'oid': oid, 'reports': rows});
          reports += rows.length;
        } finally {
          if (clear is Uint8List) clear.fillRange(0, clear.length, 0);
        }
      } finally {
        key.destroy();
      }
    }
    return (accounts: accounts.length, reports: reports);
  }
}

/// Strictly separate AppFolder namespace; no school-data or profile methods.
abstract interface class AnalyticsArchiveCloud {
  Future<Set<int>> listDays();
  Future<AnalyticsArchiveDay?> read(int day);
  Future<AnalyticsArchiveDay> create(AnalyticsArchiveDay day);
  Future<void> remove(int day);
  void close();
}

/// Foreground authenticated owner lifecycle, bounded weekly catch-up.
/// All data saved in OneDrive is ciphertext; keys are fetched only to verify.
final class OwnerAnalyticsArchiveSync extends ChangeNotifier {
  OwnerAnalyticsArchiveSync({
    required this.accountScope,
    required this.active,
    required this.fetchStatus,
    required this.fetchDay,
    required this.fetchKeys,
    required this.openCloud,
    SharedPreferencesAsync? preferences,
  }) : _prefs = preferences ?? SharedPreferencesAsync();
  final String accountScope;
  final bool Function() active;
  final Future<AnalyticsArchiveStatus> Function() fetchStatus;
  final Future<AnalyticsArchiveDay> Function(int) fetchDay;
  final Future<Map<String, dynamic>> Function(int) fetchKeys;
  final Future<AnalyticsArchiveCloud> Function() openCloud;
  final SharedPreferencesAsync _prefs;
  String get _stamp => 'jstudios.analytics.archive.checked.$accountScope';
  bool _closed = false, busy = false, failed = false;
  bool get _valid => !_closed && active();
  AnalyticsArchiveStatus? status;
  int? savedDays;
  int pendingDays = 0, missingDays = 0;
  ({int accounts, int reports})? lastVerification;
  AnalyticsArchiveCloud? _cloud;
  DateTime? _lastAttempt;
  Timer? _timer;
  void start() {
    if (_closed || _timer != null) return;
    unawaited(sync());
    _timer = Timer.periodic(const Duration(hours: 6), (_) => unawaited(sync()));
  }

  void _requireActive() {
    if (!_valid) throw StateError('Owner archive session ended');
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<Uint8List?> download() async {
    _requireActive();
    if (busy) throw StateError('Archive busy');
    busy = true;
    _notify();
    AnalyticsArchiveCloud? cloud;
    try {
      final current = await fetchStatus();
      _requireActive();
      if (!current.enabled || current.keyDays.isEmpty) return null;
      cloud = await openCloud();
      _cloud = cloud;
      _requireActive();
      final days = <Map<String, Object?>>[];
      for (final day in current.keyDays.toList()..sort()) {
        final file = await cloud.read(day);
        _requireActive();
        if (file == null || file.day != day) {
          throw StateError('Missing archive day');
        }
        final keys = await fetchKeys(day);
        _requireActive();
        final accounts = <Map<String, Object?>>[];
        await file.verify(keys, output: accounts);
        _requireActive();
        if (accounts.isEmpty) throw StateError('Archive authorization changed');
        days.add({
          'dateUtc': DateTime.fromMillisecondsSinceEpoch(
            day * 86400000,
            isUtc: true,
          ).toIso8601String().substring(0, 10),
          'accounts': accounts,
        });
      }
      final latest = await fetchStatus();
      _requireActive();
      if (!latest.enabled ||
          !setEquals(current.keyDays, latest.keyDays) ||
          !mapEquals(current.grants, latest.grants)) {
        throw StateError('Archive changed');
      }
      return Uint8List.fromList(
        utf8.encode(
          const JsonEncoder.withIndent('  ').convert({'v': 1, 'days': days}),
        ),
      );
    } finally {
      cloud?.close();
      if (identical(_cloud, cloud)) _cloud = null;
      busy = false;
      _notify();
    }
  }

  Future<void> sync({bool force = false}) async {
    if (!_valid || busy) return;
    final now = DateTime.now().toUtc(), today = analyticsUtcDay(now);
    final last = _lastAttempt;
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(minutes: 15)) {
      return;
    }
    busy = true;
    failed = false;
    _lastAttempt = now;
    _notify();
    AnalyticsArchiveCloud? cloud;
    try {
      final previous = await _prefs.getInt(_stamp);
      _requireActive();
      if (!force &&
          status != null &&
          previous != null &&
          previous <= today &&
          today - previous < 7) {
        return;
      }
      final current = await fetchStatus();
      _requireActive();
      status = current;
      if (!current.enabled) return;
      if (!force &&
          previous != null &&
          previous <= today &&
          today - previous < 7) {
        return;
      }
      cloud = await openCloud();
      _cloud = cloud;
      _requireActive();
      final days = Set<int>.of(await cloud.listDays());
      _requireActive();
      final missing =
          current.availableDays
              .where(
                (day) => !days.contains(day) || !current.keyDays.contains(day),
              )
              .toList()
            ..sort();
      // Verify before reporting a newly created file as saved. A second
      // owner device may win the create race; never overwrite its file.
      for (final day in missing.take(14)) {
        _requireActive();
        final export = await fetchDay(day);
        _requireActive();
        if (export.empty) continue;
        final stored = await cloud.create(export);
        _requireActive();
        final keys = await fetchKeys(day);
        _requireActive();
        final proof = await stored.verify(keys);
        _requireActive();
        if (proof.accounts > 0) {
          days.add(day);
          lastVerification = proof;
        }
      }
      final refreshed = await fetchStatus();
      _requireActive();
      if (!refreshed.enabled) throw StateError('Owner archive disabled');
      status = refreshed;
      // A missing grant is not permission to remove existing OneDrive files.
      final obsolete = days
          .difference(refreshed.keyDays)
          .difference(refreshed.availableDays);
      final known = days.intersection(refreshed.keyDays);
      lastVerification = null;
      savedDays = known.length;
      missingDays =
          obsolete.length +
          refreshed.keyDays
              .difference(days)
              .difference(refreshed.availableDays)
              .length;
      pendingDays = refreshed.availableDays.difference(known).length;
      if (known.isNotEmpty) {
        final latest = known.reduce((a, b) => a > b ? a : b);
        final file = await cloud.read(latest);
        _requireActive();
        if (file == null) {
          savedDays = known.length - 1;
          missingDays++;
          return;
        }
        final keys = await fetchKeys(latest);
        _requireActive();
        lastVerification = await file.verify(keys);
        _requireActive();
      }
      if (pendingDays == 0 && missingDays == 0 && obsolete.isEmpty) {
        await _prefs.setInt(_stamp, today);
      }
    } catch (_) {
      if (_valid) failed = true;
    } finally {
      cloud?.close();
      if (identical(_cloud, cloud)) _cloud = null;
      busy = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    _cloud?.close();
    _cloud = null;
    status = null;
    lastVerification = null;
    super.dispose();
  }
}
