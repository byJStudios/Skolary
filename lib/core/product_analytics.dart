// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'platform/browser_transaction_lock.dart';
import 'product_diagnostics.dart';

abstract final class ProductAnalyticsPolicy {
  // Explicit build capability only; an authenticated, current account
  // choice is required separately for every report.
  static const productionCollectionEnabled = bool.fromEnvironment(
    'SKOLARY_ANALYTICS_CONSENT_UI',
  );
  static bool canCollect() => productionCollectionEnabled;
  // Read capabilities are independent of opt-in reporting and archive grants.
  static const activityV4 = bool.fromEnvironment('SKOLARY_OWNER_ACTIVITY_V4');
  static const extendedAuthority = bool.fromEnvironment(
    'SKOLARY_OWNER_ACTIVITY_V3',
  );
  static const archiveAuthority = bool.fromEnvironment(
    'SKOLARY_OWNER_ARCHIVE_API',
  );
  static const ownerPanelEnabled = bool.fromEnvironment(
    'SKOLARY_OWNER_ANALYTICS_PANEL',
  );
}

bool validAnalyticsRevision(String value) =>
    RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

enum ProductMetric {
  opens,
  calendar,
  grades,
  absences,
  syncOk,
  syncError,
  updateOk,
  updateError,
}

enum ProductPlatform { android, windows, web }

enum ProductChannel { owner, public, windows, pwa, local }

String windowsProductLabel(String value) {
  final label = value.trim();
  if (RegExp(
    r'(?:^|\s)(?:system product name|system manufacturer|system version|default string|to be filled by o\.?e\.?m\.?|not specified|not applicable|unknown|none|oem|n/a)$',
    caseSensitive: false,
  ).hasMatch(label)) {
    return 'Windows-PC';
  }
  return label;
}

bool validProductDevice(String value) =>
    value == value.trim() &&
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ._()+/-]{0,79}$').hasMatch(value);

bool validProductChannel(ProductPlatform platform, ProductChannel channel) =>
    switch (platform) {
      ProductPlatform.android => const [
        ProductChannel.owner,
        ProductChannel.public,
        ProductChannel.local,
      ].contains(channel),
      ProductPlatform.windows => const [
        ProductChannel.windows,
        ProductChannel.owner,
        ProductChannel.local,
      ].contains(channel),
      ProductPlatform.web => channel == ProductChannel.pwa,
    };

ProductChannel productChannelForBuild(ProductPlatform platform) {
  const ota = String.fromEnvironment('SKOLARY_OTA_CHANNEL');
  const owner = bool.fromEnvironment('SKOLARY_OWNER_OTA_ENABLED');
  if (platform == ProductPlatform.web) return ProductChannel.pwa;
  if (owner && ota == 'owner') return ProductChannel.owner;
  if (platform == ProductPlatform.windows) return ProductChannel.windows;
  return ota == 'pilot' || ota == 'stable'
      ? ProductChannel.public
      : ProductChannel.local;
}

int analyticsUtcDay(DateTime now) =>
    now.toUtc().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

const _maxCounter = 1000;

Map<ProductMetric, int> _decodeCounts(Object? raw, {required int maximum}) {
  if (raw is! Map ||
      raw.length != ProductMetric.values.length ||
      ProductMetric.values.any(
        (m) =>
            raw[m.name] is! int ||
            (raw[m.name] as int) < 0 ||
            (raw[m.name] as int) > maximum,
      )) {
    throw const FormatException('Invalid analytics counts');
  }
  return Map.unmodifiable({
    for (final m in ProductMetric.values) m: raw[m.name] as int,
  });
}

Map<String, int> _encodeCounts(Map<ProductMetric, int> counts) => {
  for (final m in ProductMetric.values) m.name: counts[m]!,
};

final class ProductDailyReport {
  ProductDailyReport({
    required this.day,
    required this.installation,
    required this.platform,
    required this.build,
    required Map<ProductMetric, int> counts,
    this.device,
    this.channel,
  }) : counts = _decodeCounts(_encodeCounts(counts), maximum: _maxCounter) {
    if (day < 0 ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(installation) ||
        installation == '00000000000000000000000000000000' ||
        build < 1 ||
        build > 999999 ||
        (device == null) != (channel == null) ||
        (device != null &&
            (!validProductDevice(device!) ||
                !validProductChannel(platform, channel!)))) {
      throw const FormatException('Invalid analytics report');
    }
  }

  final int day;
  final String installation;
  final ProductPlatform platform;
  final int build;
  final String? device;
  final ProductChannel? channel;
  final Map<ProductMetric, int> counts;

  Map<String, Object> toJson() => {
    'v': device == null ? 1 : 2,
    'day': day,
    'installation': installation,
    'platform': platform.name,
    'build': build,
    'counts': _encodeCounts(counts),
    'device': ?device,
    if (channel != null) 'channel': channel!.name,
  };

  factory ProductDailyReport.fromJson(Object? raw) {
    if (raw is! Map ||
        ![1, 2].contains(raw['v']) ||
        raw.length != (raw['v'] == 2 ? 8 : 6) ||
        (raw['v'] == 2 &&
            (raw['device'] is! String ||
                raw['channel'] is! String ||
                !ProductChannel.values.any((c) => c.name == raw['channel']))) ||
        raw['day'] is! int ||
        raw['installation'] is! String ||
        raw['platform'] is! String ||
        raw['build'] is! int ||
        !ProductPlatform.values.any((p) => p.name == raw['platform'])) {
      throw const FormatException('Invalid analytics report');
    }
    return ProductDailyReport(
      day: raw['day'] as int,
      installation: raw['installation'] as String,
      platform: ProductPlatform.values.byName(raw['platform'] as String),
      build: raw['build'] as int,
      counts: _decodeCounts(raw['counts'], maximum: _maxCounter),
      device: raw['v'] == 2 ? raw['device'] as String : null,
      channel: raw['v'] == 2
          ? ProductChannel.values.byName(raw['channel'] as String)
          : null,
    );
  }
}

typedef ProductReportSender = Future<bool> Function(ProductDailyReport report);

/// No event stream: at most two days and two build generations are retained
/// locally. Counters stay monotonic even after an upload, so retries cannot
/// inflate totals. No persistent token or personal content.
final class ProductAnalyticsJournal {
  ProductAnalyticsJournal({
    required this.accountScope,
    required this.platform,
    required this.build,
    required this.active,
    required this.enabled,
    this.deviceProvider,
    this.channel,
    this.consentRevision,
    SharedPreferencesAsync? preferences,
    DateTime Function()? clock,
    Random? random,
  }) : _prefs = preferences ?? SharedPreferencesAsync(),
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure() {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(accountScope) ||
        build < 1 ||
        build > 999999 ||
        (consentRevision != null &&
            !validAnalyticsRevision(consentRevision!)) ||
        (deviceProvider == null) != (channel == null) ||
        (channel != null && !validProductChannel(platform, channel!))) {
      throw ArgumentError('Invalid analytics scope');
    }
  }

  final String accountScope;
  final ProductPlatform platform;
  final int build;
  final bool Function() active;
  final bool Function() enabled;
  final Future<String> Function()? deviceProvider;
  final ProductChannel? channel;
  final String? consentRevision;
  String? _device;
  final SharedPreferencesAsync _prefs;
  final DateTime Function() _clock;
  final Random _random;
  static final _tails = <String, Future<void>>{};
  bool _sending = false;
  String get _key => 'jstudios.product.analytics.v1.$accountScope';
  bool get _allowed => active() && enabled();

  Future<T> _serial<T>(Future<T> Function() work) async {
    final prior = _tails[_key];
    final done = Completer<void>();
    _tails[_key] = done.future;
    try {
      if (prior != null) await prior;
      return await withBrowserTransactionLock(_key, work);
    } finally {
      if (identical(_tails[_key], done.future)) _tails.remove(_key);
      done.complete();
    }
  }

  ({String installation, List<ProductDailyReport> reports}) _empty() {
    var id = '';
    do {
      id = List.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
    } while (id == '00000000000000000000000000000000');
    return (installation: id, reports: <ProductDailyReport>[]);
  }

  Future<({String installation, List<ProductDailyReport> reports})>
  _load() async {
    final raw = await _prefs.getString(_key);
    if (raw == null) return _empty();
    if (raw.length > 8192) throw const FormatException('Analytics journal');
    final json = jsonDecode(raw);
    if (json is! Map ||
        ![3, 4].contains(json.length) ||
        json['v'] != 1 ||
        json['installation'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(json['installation'] as String) ||
        json['reports'] is! List ||
        (json['reports'] as List).length > 4) {
      throw const FormatException('Analytics journal');
    }
    final id = json['installation'] as String;
    if (json['consent'] != consentRevision) {
      return (installation: id, reports: <ProductDailyReport>[]);
    }
    final reports = (json['reports'] as List)
        .map(ProductDailyReport.fromJson)
        .toList();
    if (reports.any((d) => d.installation != id || d.platform != platform)) {
      throw const FormatException('Analytics journal scope');
    }
    return (installation: id, reports: reports);
  }

  Future<void> record(ProductMetric metric) => _record(metric);

  /// A consented foreground session is active on the new UTC day even if
  /// no feature counter changed. Do not invent another app opening.
  Future<void> ensureDay() => _record(null);

  Future<void> _record(ProductMetric? metric) async {
    // No disk access, randomness or network request before both gates.
    if (!_allowed) return;
    try {
      await _serial(() async {
        if (!_allowed) return;
        final state = await _load();
        if (!_allowed) return;
        if (deviceProvider != null && _device == null) {
          try {
            final value = await deviceProvider!();
            if (!_allowed) return;
            _device = validProductDevice(value) ? value : platform.name;
          } catch (_) {
            if (!_allowed) return;
            _device = platform.name;
          }
        }
        final day = analyticsUtcDay(_clock());
        final reports = state.reports
            .where((d) => d.day >= day - 1 && d.day <= day)
            .toList();
        final index = reports.indexWhere(
          (d) => d.day == day && d.build == build,
        );
        final old = index < 0 ? null : reports[index];
        final counts = <ProductMetric, int>{
          for (final m in ProductMetric.values) m: old?.counts[m] ?? 0,
        };
        if (metric == null && old != null) return;
        if (metric != null) {
          counts[metric] = min(_maxCounter, counts[metric]! + 1);
        }
        final next = ProductDailyReport(
          day: day,
          installation: state.installation,
          platform: platform,
          build: build,
          counts: counts,
          device: _device,
          channel: channel,
        );
        if (index >= 0) {
          reports[index] = next;
        } else {
          reports.add(next);
        }
        // Keep only the newest two build generations for each retained day.
        reports.sort(
          (a, b) => a.day == b.day
              ? b.build.compareTo(a.build)
              : b.day.compareTo(a.day),
        );
        final perDay = <int, int>{};
        final retained = reports
            .where((d) {
              final n = (perDay[d.day] ?? 0) + 1;
              perDay[d.day] = n;
              return n <= 2;
            })
            .map((d) => d.toJson())
            .toList();
        if (!_allowed) return;
        await _prefs.setString(
          _key,
          jsonEncode({
            'v': 1,
            'installation': state.installation,
            'reports': retained,
            'consent': ?consentRevision,
          }),
        );
      });
    } catch (_) {
      // Analytics is non-critical, never blocks or alters the school app.
    }
  }

  Future<void> flush(ProductReportSender send) async {
    if (!_allowed || _sending) return;
    _sending = true;
    try {
      final reports = await _serial(() async {
        if (!_allowed || await _prefs.getString(_key) == null) {
          return <ProductDailyReport>[];
        }
        final state = await _load();
        final day = analyticsUtcDay(_clock());
        return state.reports
            .where((d) => d.day >= day - 1 && d.day <= day)
            .toList();
      });
      for (final report in reports) {
        if (!_allowed || !await send(report)) break;
      }
    } catch (_) {
      // No logging of raw payloads or exceptions. Retry at a later lifecycle point.
    } finally {
      _sending = false;
    }
  }

  Future<void> discardLocal() => _serial(() async {
    final raw = await _prefs.getString(_key);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['consent'] == consentRevision) {
        await _prefs.remove(_key);
        await _prefs.remove('jstudios.product.diagnostics.$accountScope');
      }
    } catch (_) {}
  });

  static Future<void> discardAccount(String accountScope) async {
    final journal = ProductAnalyticsJournal(
      accountScope: accountScope,
      platform: ProductPlatform.android,
      build: 1,
      active: () => false,
      enabled: () => false,
    );
    await journal._serial(() async {
      final raw = await journal._prefs.getString(journal._key);
      if (raw != null) {
        final state = await journal._load();
        await journal._prefs.setString(
          journal._key,
          jsonEncode({
            'v': 1,
            'installation': state.installation,
            'reports': <Object>[],
          }),
        );
      }
      await journal._prefs.remove('jstudios.product.diagnostics.$accountScope');
    });
  }
}

/// Reuses the existing dedicated Admission API token. No new scope. The
/// injected lease must remain valid before and after the token acquisition.
final class ProductAnalyticsTransport {
  ProductAnalyticsTransport({
    required this.endpoint,
    required this.token,
    required this.active,
    required this.enabled,
    this.client,
    this.diagnostics,
    this.diagnosticsBuild,
    this.diagnosticScope,
    this.consentRevision,
  });
  final Uri endpoint;
  final Future<String> Function() token;
  final bool Function() active;
  final bool Function() enabled;
  final http.Client? client;
  final Future<Map<String, Object>> Function()? diagnostics;
  final int? diagnosticsBuild;
  final String? diagnosticScope;
  final String? consentRevision;

  Future<bool> send(ProductDailyReport report) async {
    if (!active() ||
        !enabled() ||
        endpoint.scheme != 'https' ||
        endpoint.port != 443 ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.path != '/v1/analytics/daily' ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.host !=
            'skolary-pilot-authority.julianschmitz19.workers.dev') {
      return false;
    }
    final transport = client ?? http.Client();
    try {
      final bearer = await token();
      if (!active() || !enabled() || bearer.isEmpty || bearer.length > 16384) {
        return false;
      }
      final stamp =
          '${report.day}.${report.build}.${report.installation}.$consentRevision';
      Map<String, Object>? details;
      if (diagnostics != null &&
          report.build == diagnosticsBuild &&
          report.device != null &&
          consentRevision != null &&
          report.day == analyticsUtcDay(DateTime.now())) {
        try {
          final scope = diagnosticScope;
          if (scope == null ||
              await SharedPreferencesAsync().getString(
                    'jstudios.product.diagnostics.$scope',
                  ) !=
                  stamp) {
            details = decodeDiagnostics(await diagnostics!());
          }
        } catch (_) {
          /* v2 remains valid */
        }
        if (!active() || !enabled()) return false;
      }
      final request = http.Request('POST', endpoint)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers['Authorization'] = 'Bearer $bearer'
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({
          ...report.toJson(),
          if (details != null) ...{'v': 3, 'diagnostics': details},
          'consent': ?consentRevision,
        });
      final response = await transport
          .send(request)
          .timeout(const Duration(seconds: 15));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 5),
      )) {
        if (bytes.length + chunk.length > 1024) return false;
        bytes.addAll(chunk);
      }
      if (!active() || !enabled() || response.statusCode != 200) return false;
      final raw = jsonDecode(utf8.decode(bytes));
      final accepted =
          raw is Map &&
          raw['result'] is Map &&
          raw['result']['accepted'] == true;
      if (accepted &&
          details != null &&
          diagnosticScope != null &&
          active() &&
          enabled()) {
        try {
          await SharedPreferencesAsync().setString(
            'jstudios.product.diagnostics.$diagnosticScope',
            stamp,
          );
        } catch (_) {
          /* A missing stamp only causes a retry. */
        }
      }
      return accepted;
    } catch (_) {
      return false;
    } finally {
      if (client == null) transport.close();
    }
  }
}

/// Foreground, account-scoped batching. Normal app integration never creates
/// this session while the production policy is disabled.
final class ProductAnalyticsSession {
  ProductAnalyticsSession({
    required String accountScope,
    required ProductPlatform platform,
    required int build,
    required Uri endpoint,
    required Future<String> Function() token,
    required this.active,
    required this.enabled,
    required this.foreground,
    Future<Map<String, Object>> Function()? diagnostics,
    Future<String> Function()? deviceProvider,
    ProductChannel? channel,
    String? consentRevision,
  }) {
    bool lease() => !_closed && active();
    _journal = ProductAnalyticsJournal(
      accountScope: accountScope,
      platform: platform,
      build: build,
      active: lease,
      enabled: enabled,
      deviceProvider: deviceProvider,
      channel: channel,
      consentRevision: consentRevision,
    );
    _transport = ProductAnalyticsTransport(
      diagnostics: diagnostics,
      diagnosticsBuild: build,
      diagnosticScope: accountScope,
      endpoint: endpoint,
      token: token,
      active: lease,
      enabled: enabled,
      consentRevision: consentRevision,
    );
  }
  final bool Function() active, enabled, foreground;
  late final ProductAnalyticsJournal _journal;
  late final ProductAnalyticsTransport _transport;
  final _acked = <String, String>{};
  Timer? _first, _periodic, _retry;
  int _retryCount = 0;
  bool _flushing = false;
  bool _closed = false;

  void start() {
    if (_closed || _periodic != null || !active() || !enabled()) return;
    unawaited(() async {
      await _journal.record(ProductMetric.opens);
      await flush();
    }());
    _first = Timer(const Duration(minutes: 1), () => unawaited(flush()));
    _periodic = Timer.periodic(
      const Duration(minutes: 15),
      (_) => unawaited(flush()),
    );
  }

  void record(ProductMetric metric) {
    if (!_closed && active() && enabled()) unawaited(_journal.record(metric));
  }

  Future<void> flush() async {
    if (_closed || _flushing || !active() || !enabled() || !foreground()) {
      return;
    }
    _flushing = true;
    _retry?.cancel();
    _retry = null;
    var failed = false;
    try {
      await _journal.ensureDay();
      await _journal.flush((report) async {
        if (_closed || !active() || !enabled() || !foreground()) return false;
        final key = '${report.day}:${report.build}';
        final value = jsonEncode(report.toJson());
        if (_acked[key] == value) return true;
        if (!await _transport.send(report)) {
          failed = true;
          return false;
        }
        if (_closed || !active()) return false;
        if (_acked.length >= 4 && !_acked.containsKey(key)) {
          _acked.remove(_acked.keys.first);
        }
        _acked[key] = value;
        return true;
      });
    } finally {
      _flushing = false;
      if (!failed) {
        _retryCount = 0;
      } else if (!_closed && active() && enabled() && foreground()) {
        final delay = switch (_retryCount) {
          0 => const Duration(minutes: 1),
          1 => const Duration(minutes: 2),
          _ => const Duration(minutes: 5),
        };
        if (_retryCount < 2) _retryCount++;
        _retry = Timer(delay, () => unawaited(flush()));
      }
    }
  }

  Future<void> discardLocal() => _journal.discardLocal();

  void close() {
    _closed = true;
    _first?.cancel();
    _periodic?.cancel();
    _retry?.cancel();
    _acked.clear();
  }
}

int analyticsRange(Object? days) {
  if (days is! int || ![7, 30, 90].contains(days)) {
    throw const FormatException('Analytics range');
  }
  return days;
}

final class ProductAnalyticsSummary {
  static int _summaryDays(Map<String, dynamic> raw) =>
      raw['v'] == 4 && raw['days'] == 365 ? 365 : analyticsRange(raw['days']);
  List<({String label, int installations})>? currentBuilds;
  ProductAnalyticsSummary.fromJson(Map<String, dynamic> raw)
    : days = _summaryDays(raw),
      installations = _integer(raw['installations'], 2400 * _summaryDays(raw)),
      counts = _decodeCounts(
        raw['counts'],
        maximum: 2400 * _summaryDays(raw) * 1000,
      ),
      otherBuilds = _integer(raw['otherBuilds'], 2400 * _summaryDays(raw)),
      platforms = _groups(raw['byPlatform'], 'platform', 3, _summaryDays(raw)),
      builds = _groups(raw['byBuild'], 'build', 20, _summaryDays(raw)) {
    final snapshot = raw['v'] == 4;
    if (snapshot) {
      currentBuilds = _groups(
        raw['currentBuilds'],
        'build',
        installations,
        days,
      );
      if (currentBuilds!.fold<int>(0, (n, b) => n + b.installations) !=
              installations ||
          currentBuilds!.any((b) => b.installations == 0)) {
        throw const FormatException('Current builds');
      }
    }
    if (!((snapshot && raw.length == 10) ||
            (raw['v'] == 1 && raw.length == 7) ||
            ((raw['v'] == 2 || raw['v'] == 3) && raw.length == 9)) ||
        platforms.any((row) => row.installations > installations) ||
        builds.any((row) => row.installations > installations)) {
      throw const FormatException('Invalid analytics summary');
    }
    if (snapshot || raw['v'] == 2 || raw['v'] == 3) {
      final extended = snapshot || raw['v'] == 3;
      final stride = days == 365
          ? 31
          : extended && days == 90
          ? 7
          : 1;
      int covered = 0;
      activeAccounts = _integer(raw['activeAccounts'], 100);
      final series = raw['daily'];
      if (series is! List ||
          (days == 365
              ? series.isEmpty || series.length > 13
              : series.length != (days / stride).ceil()) ||
          activeAccounts! > installations) {
        throw const FormatException('Analytics timeline');
      }
      final points = <ProductAnalyticsPoint>[];
      for (final item in series) {
        if (item is! Map ||
            item.length !=
                (snapshot
                    ? 6
                    : extended
                    ? 4
                    : 3)) {
          throw const FormatException('Analytics point');
        }
        final bucket = extended && item['counts'] != null
            ? _decodeCounts(item['counts'], maximum: 2400000 * stride)
            : null;
        final installs = extended
            ? _integer(item['installations'], installations)
            : null;
        if (extended &&
            (!item.containsKey('counts') ||
                (bucket == null) != (installs == 0) ||
                (installs == 0) != (item['users'] == 0))) {
          throw const FormatException('Analytics coverage');
        }
        final point = ProductAnalyticsPoint(
          span: snapshot
              ? _integer(item['span'], stride)
              : stride.clamp(1, days - points.length * stride),
          firstSeen: snapshot ? _integer(item['firstSeen'], installs!) : null,
          installations: installs,
          metrics: bucket,
          day: _integer(item['day'], 1000000),
          users: _integer(item['users'], 100),
          opens: extended
              ? (bucket?[ProductMetric.opens] ?? 0)
              : _integer(item['opens'], 2400000),
        );
        final date = DateTime.fromMillisecondsSinceEpoch(
          point.day * 86400000,
          isUtc: true,
        );
        final length = days == 365
            ? DateTime.utc(date.year, date.month + 1).difference(date).inDays
            : stride;
        if (covered >= days || point.span != length.clamp(1, days - covered)) {
          throw const FormatException('Bucket coverage');
        }
        covered += point.span;
        if ((points.isNotEmpty &&
                point.day != points.last.day + points.last.span) ||
            point.users > activeAccounts! ||
            point.opens > counts[ProductMetric.opens]!) {
          throw const FormatException('Analytics timeline');
        }
        points.add(point);
      }
      if (covered != days ||
          (snapshot &&
              points.fold<int>(0, (n, p) => n + p.firstSeen!) >
                  installations)) {
        throw const FormatException('Invalid coverage');
      }
      if (points.fold<int>(0, (sum, p) => sum + p.opens) !=
          counts[ProductMetric.opens]!) {
        throw const FormatException('Analytics totals');
      }
      if (extended) {
        for (final metric in ProductMetric.values) {
          if (points.fold<int>(
                0,
                (sum, p) => sum + (p.metrics?[metric] ?? 0),
              ) !=
              counts[metric]) {
            throw const FormatException('Analytics metric totals');
          }
        }
      }
      daily = List.unmodifiable(points);
    } else {
      activeAccounts = null;
      daily = const [];
    }
  }

  late final int? activeAccounts;
  late final List<ProductAnalyticsPoint> daily;
  final int installations, days;
  final Map<ProductMetric, int> counts;
  final int otherBuilds;
  final List<({String label, int installations})> platforms, builds;

  static int _integer(Object? value, int max) {
    if (value is! int || value < 0 || value > max) {
      throw const FormatException('Invalid analytics summary');
    }
    return value;
  }

  static List<({String label, int installations})> _groups(
    Object? raw,
    String key,
    int max,
    int days,
  ) {
    if (raw is! List || raw.length > max) {
      throw const FormatException('Invalid analytics groups');
    }
    final result = <({String label, int installations})>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item is! Map || item.length != 2) {
        throw const FormatException('Invalid analytics group');
      }
      final value = item[key];
      final String label;
      if (key == 'platform') {
        if (value is! String ||
            !ProductPlatform.values.any((p) => p.name == value)) {
          throw const FormatException('Invalid platform');
        }
        label = value;
      } else {
        label = _integer(value, 999999).toString();
        if (label == '0') throw const FormatException('Invalid build');
      }
      if (!seen.add(label)) {
        throw const FormatException('Duplicate analytics group');
      }
      result.add((
        label: label,
        installations: _integer(item['installations'], 2400 * days),
      ));
    }
    return List.unmodifiable(result);
  }
}

final class ProductAnalyticsPoint {
  final int span;
  final int? installations, firstSeen;
  final Map<ProductMetric, int>? metrics;
  const ProductAnalyticsPoint({
    this.span = 1,
    this.firstSeen,
    this.installations,
    this.metrics,
    required this.day,
    required this.users,
    required this.opens,
  });
  final int day, users, opens;
}

final class ProductAnalyticsAccount {
  ProductAnalyticsAccount.fromJson(Object? raw, {int days = 7}) {
    analyticsRange(days);
    if (raw is! Map || raw.length != 5) {
      throw const FormatException('Analytics account');
    }
    email = _analyticsEmail(raw['email']);
    oid = _analyticsOid(raw['oid']);
    installations = ProductAnalyticsSummary._integer(
      raw['installations'],
      24 * days,
    );
    opens = ProductAnalyticsSummary._integer(raw['opens'], 24000 * days);
    lastDay = ProductAnalyticsSummary._integer(raw['lastDay'], 1000000);
    if (installations < 1) throw const FormatException('Analytics account');
  }
  late final String email, oid;
  late final int installations, opens, lastDay;
}

String _analyticsEmail(Object? value) {
  if (value is! String ||
      value.length > 254 ||
      value != value.trim().toLowerCase() ||
      !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value) ||
      value.codeUnits.any((c) => c < 33 || c == 127)) {
    throw const FormatException('Analytics identity');
  }
  return value;
}

String _analyticsOid(Object? value) {
  if (value is! String ||
      !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
          .hasMatch(value) ||
      value == '00000000-0000-0000-0000-000000000000') {
    throw const FormatException('Analytics identity');
  }
  return value;
}

List<ProductAnalyticsAccount> decodeProductAnalyticsAccounts(
  Map<String, dynamic> raw, {
  int days = 7,
}) {
  analyticsRange(days);
  final accounts = raw['accounts'];
  if (raw.length != 3 ||
      raw['v'] != 1 ||
      raw['days'] != days ||
      accounts is! List ||
      accounts.length > 100) {
    throw const FormatException('Analytics accounts');
  }
  final result = accounts
      .map((raw) => ProductAnalyticsAccount.fromJson(raw, days: days))
      .toList();
  if (result.map((a) => a.email).toSet().length != result.length ||
      result.map((a) => a.oid).toSet().length != result.length) {
    throw const FormatException('Duplicate analytics accounts');
  }
  return List.unmodifiable(result);
}

final class ProductAnalyticsDevice {
  ProductAnalyticsDevice.fromJson(Object? raw, {int days = 7}) {
    analyticsRange(days);
    if (raw is! Map ||
        raw.length != (raw.containsKey('diagnostics') ? 7 : 6) ||
        raw['platform'] is! String ||
        !ProductPlatform.values.any((p) => p.name == raw['platform'])) {
      throw const FormatException('Analytics device');
    }
    platform = ProductPlatform.values.byName(raw['platform'] as String);
    build = ProductAnalyticsSummary._integer(raw['build'], 999999);
    lastDay = ProductAnalyticsSummary._integer(raw['lastDay'], 1000000);
    counts = _decodeCounts(raw['counts'], maximum: 24000 * days);
    final model = raw['device'], distribution = raw['channel'];
    if (build == 0 ||
        (model == null) != (distribution == null) ||
        (model != null &&
            (model is! String ||
                !validProductDevice(model) ||
                distribution is! String ||
                !ProductChannel.values.any(
                  (c) =>
                      c.name == distribution &&
                      validProductChannel(platform, c),
                )))) {
      throw const FormatException('Analytics device metadata');
    }
    diagnostics = raw.containsKey('diagnostics')
        ? decodeDiagnostics(raw['diagnostics'])
        : const {};
    device = platform == ProductPlatform.windows && model is String
        ? windowsProductLabel(model)
        : model as String?;
    channel = distribution == null
        ? null
        : ProductChannel.values.byName(distribution as String);
  }
  late final ProductPlatform platform;
  late final int build, lastDay;
  late final Map<String, Object> diagnostics;
  late final String? device;
  late final ProductChannel? channel;
  late final Map<ProductMetric, int> counts;
}

List<ProductAnalyticsDevice> decodeProductAnalyticsDevices(
  Map<String, dynamic> raw,
  ProductAnalyticsAccount account, {
  int days = 7,
}) {
  analyticsRange(days);
  final devices = raw['devices'];
  if (raw.length != 5 ||
      raw['v'] != 1 ||
      raw['days'] != days ||
      _analyticsEmail(raw['email']) != account.email ||
      _analyticsOid(raw['oid']) != account.oid ||
      devices is! List ||
      devices.length > 24 * days) {
    throw const FormatException('Analytics device response');
  }
  return List.unmodifiable(
    devices.map((raw) => ProductAnalyticsDevice.fromJson(raw, days: days)),
  );
}
