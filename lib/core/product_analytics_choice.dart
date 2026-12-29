// Account consent is independent of the admission/license decision.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'product_analytics.dart';

final class ProductAnalyticsChoice {
  const ProductAnalyticsChoice({
    required this.available,
    required this.enabled,
    required this.revision,
    this.retentionDays = 30,
    this.generation,
  });
  final bool available, enabled;
  final String? revision, generation;
  String? get grant => generation ?? revision;
  final int retentionDays;

  bool get uninitialized => available && revision == null;
  bool? get setupValue => available ? enabled || uninitialized : null;
  factory ProductAnalyticsChoice.fromJson(Object? raw) {
    if (raw is! Map ||
        ![1, 2, 3].contains(raw['v']) ||
        raw.length !=
            (raw['v'] == 3
                ? 6
                : raw['v'] == 2
                ? 5
                : 4) ||
        (raw['v'] == 3 &&
            (!raw.containsKey('generation') ||
                (raw['revision'] == null
                    ? raw['generation'] != null
                    : raw['generation'] is! String ||
                          !validAnalyticsRevision(
                            raw['generation'] as String,
                          )))) ||
        (raw['v'] != 1 && ![30, 90].contains(raw['retentionDays'])) ||
        raw['available'] is! bool ||
        raw['enabled'] is! bool ||
        (raw['revision'] != null &&
            (raw['revision'] is! String ||
                !validAnalyticsRevision(raw['revision'] as String))) ||
        (raw['enabled'] == true && raw['revision'] == null)) {
      throw const FormatException('Analytics choice');
    }
    return ProductAnalyticsChoice(
      available: raw['available'] as bool,
      enabled: raw['enabled'] as bool,
      revision: raw['revision'] as String?,
      generation: raw['v'] == 3 ? raw['generation'] as String? : null,
      retentionDays: raw['v'] != 1 ? raw['retentionDays'] as int : 30,
    );
  }
}

typedef ProductChoiceRequest = Future<ProductAnalyticsChoice> Function(
  Map<String, Object?> request,
);

final class ProductAnalyticsChoiceTransport {
  ProductAnalyticsChoiceTransport({
    required this.endpoint,
    required this.token,
    required this.active,
    this.client,
  });
  final Uri endpoint;
  final Future<String> Function() token;
  final bool Function() active;
  final http.Client? client;

  Future<ProductAnalyticsChoice> request(Map<String, Object?> choice) async {
    if (!active() ||
        endpoint.scheme != 'https' ||
        endpoint.port != 443 ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.host !=
            'skolary-pilot-authority.julianschmitz19.workers.dev' ||
        endpoint.path != '/v1/analytics/preference' ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw StateError('Analytics unavailable');
    }
    final transport = client ?? http.Client();
    try {
      final bearer = await token();
      if (!active() || bearer.isEmpty || bearer.length > 16384) {
        throw StateError('Analytics unavailable');
      }
      final req = http.Request('POST', endpoint)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers['Authorization'] = 'Bearer $bearer'
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(choice['v'] == 2 ? {...choice, 'v': 3} : choice);
      final response = await transport
          .send(req)
          .timeout(const Duration(seconds: 15));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 5),
      )) {
        if (bytes.length + chunk.length > 1024) {
          throw const FormatException('Analytics choice');
        }
        bytes.addAll(chunk);
      }
      if (!active() || response.statusCode != 200) {
        throw StateError('Analytics unavailable');
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map || decoded.length != 1) {
        throw const FormatException('Analytics choice');
      }
      return ProductAnalyticsChoice.fromJson(decoded['result']);
    } finally {
      if (client == null) transport.close();
    }
  }
}

/// No metrics are recorded until the current authenticated choice has
/// been read. A short in-memory lease bounds collection on offline devices.
/// Pending withdrawals survive app restart and retry without an enable retry.
final class ProductAnalyticsChoiceController extends ChangeNotifier {
  ProductAnalyticsChoiceController({
    required this.accountScope,
    required this.request,
    required this.active,
    required this.foreground,
    this.noticeVersion = 1,
    SharedPreferencesAsync? preferences,
    DateTime Function()? clock,
  }) : _prefs = preferences ?? SharedPreferencesAsync(),
       _clock = clock ?? DateTime.now {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(accountScope)) {
      throw ArgumentError('Analytics account');
    }
  }
  final String accountScope;
  final ProductChoiceRequest request;
  final bool Function() active, foreground;
  final int noticeVersion;
  final SharedPreferencesAsync _prefs;
  final DateTime Function() _clock;
  String get _pendingKey => 'jstudios.product.analytics.withdraw.$accountScope';
  String get _pauseKey => 'jstudios.product.analytics.pause.$accountScope';
  bool _pause = false;
  String get _detailsKey => 'jstudios.product.details.v105.$accountScope';
  String? _detailsRevision;
  bool get detailsAllowed =>
      choice?.enabled == true &&
      choice?.revision != null &&
      choice?.grant == _detailsRevision;
  ProductAnalyticsChoice? choice;
  DateTime? _confirmedAt;
  bool busy = false,
      pendingWithdrawal = false,
      unavailable = false,
      _closed = false;
  Timer? _timer, _retry;
  int _retryAttempt = 0;
  bool get _valid => !_closed && active();

  bool permits(String revision) {
    final at = _confirmedAt, now = _clock(), value = choice;
    return _valid &&
        !pendingWithdrawal &&
        at != null &&
        !now.isBefore(at) &&
        now.difference(at) < const Duration(minutes: 10) &&
        value?.available == true &&
        value?.enabled == true &&
        value?.revision == revision;
  }

  void start() {
    if (!_valid || _timer != null) return;
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      // Read only the account choice; disabled clients never report metrics.
      // A fresh owner-attested choice can therefore arrive without a popup.
      if (foreground()) {
        unawaited(refresh());
      }
    });
  }

  void _scheduleRetry() {
    _retry?.cancel();
    _retry = null;
    if (!_valid || !unavailable) {
      _retryAttempt = 0;
      return;
    }
    if (!foreground()) return;
    final delay = switch (_retryAttempt) {
      0 => const Duration(seconds: 30),
      1 => const Duration(minutes: 1),
      2 => const Duration(minutes: 2),
      _ => const Duration(minutes: 5),
    };
    if (_retryAttempt < 3) _retryAttempt++;
    _retry = Timer(delay, () {
      _retry = null;
      if (_valid && foreground()) unawaited(refresh());
    });
  }

  void _notify() {
    if (_valid) notifyListeners();
  }

  void _accept(ProductAnalyticsChoice value) {
    choice = value;
    _confirmedAt = _clock();
    unavailable = false;
  }

  Future<void> refresh({bool initialize = false}) async {
    if (!_valid || busy) return;
    _retry?.cancel();
    _retry = null;
    busy = true;
    _notify();
    try {
      final erase = await _prefs.getBool(_pendingKey) ?? false;
      _pause = !erase && (_pause || (await _prefs.getBool(_pauseKey) ?? false));
      pendingWithdrawal = pendingWithdrawal || erase || _pause;
      if (!_valid) return;
      var current = await request({'v': noticeVersion, 'action': 'get'});
      if (_valid && initialize && !pendingWithdrawal && current.uninitialized) {
        current = await request({'v': 2, 'action': 'initialize'});
      }
      if (!_valid) return;
      _detailsRevision = await _prefs.getString(_detailsKey);
      if (!_valid) return;
      // Migrate only a matching b106 device grant, never a remote opt-in.
      if (_detailsRevision != null &&
          _detailsRevision == current.revision &&
          current.generation != null &&
          current.generation != _detailsRevision) {
        await _prefs.setString(_detailsKey, current.generation!);
        _detailsRevision = current.generation;
      }
      if (pendingWithdrawal) {
        if (!_pause || current.enabled || current.uninitialized) {
          current = await request({
            'v': noticeVersion,
            'action': 'toggle',
            'enabled': false,
            'revision': current.revision,
          });
        }
        if (!_valid) return;
        if (current.enabled) throw StateError('Withdrawal unconfirmed');
        await _prefs.remove(_pauseKey);
        await _prefs.remove(_pendingKey);
        _pause = false;
        if (!_valid) return;
        pendingWithdrawal = false;
      }
      _accept(current);
    } catch (error) {
      debugPrint('SKOLARY_ANALYTICS preference_failed ${error.runtimeType}');
      _confirmedAt = null;
      unavailable = true;
    } finally {
      busy = false;
      _notify();
      _scheduleRetry();
    }
  }

  Future<void> change(
    bool enabled, {
    bool allowDetails = false,
    bool toggle = false,
  }) async {
    if (!_valid || busy) return;
    if (enabled &&
        (choice?.available != true || pendingWithdrawal || unavailable)) {
      return;
    }
    busy = true;
    if (!enabled) {
      _pause = toggle;
      pendingWithdrawal = true;
      _confirmedAt = null;
    }
    _notify();
    try {
      if (!enabled) {
        await _prefs.setBool(_pause ? _pauseKey : _pendingKey, true);
        if (!_valid) return;
        // Stop locally first. Retry the withdrawal on reconnect if the
        // network or another device changes the current server revision.
      }
      final current = enabled
          ? choice!
          : await request({'v': noticeVersion, 'action': 'get'});
      if (!_valid) return;
      final result = await request({
        'v': noticeVersion,
        'action': toggle || !enabled ? 'toggle' : 'set',
        'enabled': enabled,
        'revision': current.revision,
      });
      if (!_valid) return;
      if (result.enabled != enabled) {
        throw StateError('Analytics choice unconfirmed');
      }
      if (!enabled) {
        await _prefs.remove(_pauseKey);
        await _prefs.remove(_pendingKey);
        _pause = false;
        if (!_valid) return;
        pendingWithdrawal = false;
      }
      _accept(result);
      // Carry a device grant only through a locally verified transition.
      // A support action or another installation cannot mint one.
      if (((enabled && allowDetails) ||
              (toggle &&
                  current.revision != null &&
                  current.grant == _detailsRevision &&
                  current.generation == null)) &&
          noticeVersion == 2 &&
          result.revision != null) {
        await _prefs.setString(_detailsKey, result.grant!);
        if (_valid) _detailsRevision = result.grant;
      }
    } catch (error) {
      debugPrint('SKOLARY_ANALYTICS preference_failed ${error.runtimeType}');
      _confirmedAt = null;
      unavailable = true;
    } finally {
      busy = false;
      _notify();
      _scheduleRetry();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    _retry?.cancel();
    super.dispose();
  }
}
