import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import 'pilot_directory_lookup.dart';
import 'product_analytics.dart';
import 'product_analytics_choice.dart';
import 'product_analytics_archive.dart';

/// Version 2 invitations are signed only by the authoritative registry.
/// The owner device's signing key authenticates admin requests, never v2
/// invitations. No network is needed to verify a previously issued code.
class CentralPilotLicense {
  const CentralPilotLicense({
    required this.email,
    required this.issued,
    required this.expires,
    required this.code,
    this.approved = false,
    this.objectId,
  });

  final String email;
  final int issued;
  final int expires;
  final String code;
  final bool approved;
  final String? objectId;

  static const issuer = 'skolary-pilot-authority-v1';
  static const _maximumDuration = 365 * Duration.millisecondsPerDay;
  static const _clockTolerance = 5 * Duration.millisecondsPerMinute;

  static String encode(List<int> value) =>
      base64UrlEncode(value).replaceAll('=', '');

  static List<int> decode(String value, int maximumLength) {
    if (value.isEmpty ||
        value.length > maximumLength ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      throw const FormatException('Invalid base64url');
    }
    final result = base64Url.decode(base64Url.normalize(value));
    if (encode(result) != value) {
      throw const FormatException('Noncanonical base64url');
    }
    return result;
  }

  static bool validPin(String pin) {
    try {
      return decode(pin, 43).length == 32;
    } catch (_) {
      return false;
    }
  }

  // A bounded, pinned keyring allows planned rollover without invalidating
  // already issued v2 licenses. Never fetch trust roots from the service.
  static bool validKeyring(String primary, List<String> additional) {
    final pins = [primary, ...additional];
    return pins.length <= 4 &&
        pins.toSet().length == pins.length &&
        pins.every(validPin);
  }

  static bool validEmail(String value) =>
      value.length <= 254 &&
      value == value.trim().toLowerCase() &&
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value);

  static Future<CentralPilotLicense?> verify({
    required String code,
    required String authorityPin,
    List<String> additionalPins = const [],
    required String tenant,
    required String email,
    required DateTime now,
    bool requireActive = true,
  }) async {
    try {
      if (code.length > 4096 || !validKeyring(authorityPin, additionalPins)) {
        return null;
      }
      final parts = code.trim().split('.');
      if (parts.length != 2) return null;
      final raw = decode(parts[0], 3500);
      final signature = decode(parts[1], 86);
      if (signature.length != 64) return null;
      final payload = jsonDecode(utf8.decode(raw));
      if (payload is! Map<String, dynamic> ||
          payload.length != 7 ||
          payload['v'] != 2 ||
          payload['issuer'] != issuer ||
          payload['tenant'] != tenant ||
          payload['email'] != email ||
          !validEmail(email)) {
        return null;
      }
      final id = payload['id'];
      final issued = payload['issued'];
      final expires = payload['expires'];
      final current = now.toUtc().millisecondsSinceEpoch;
      if (id is! String ||
          decode(id, 22).length != 16 ||
          issued is! int ||
          expires is! int ||
          issued < 0 ||
          issued > current + _clockTolerance ||
          expires <= issued ||
          expires - issued > _maximumDuration ||
          (requireActive && expires <= current)) {
        return null;
      }
      var accepted = false;
      for (final pin in [authorityPin, ...additionalPins]) {
        if (await Ed25519().verify(
          raw,
          signature: Signature(
            signature,
            publicKey: SimplePublicKey(
              decode(pin, 43),
              type: KeyPairType.ed25519,
            ),
          ),
        )) {
          accepted = true;
          break;
        }
      }
      return accepted
          ? CentralPilotLicense(
              email: email,
              issued: issued,
              expires: expires,
              code: code.trim(),
            )
          : null;
    } catch (_) {
      return null;
    }
  }
}

/// A separately typed, immutable-account grant for the code-free access
/// protocol. It cannot be used as an admin invitation or registry record.
/// The current v2 protocol remains unchanged until the new server endpoint
/// and Microsoft API audience have been configured and accepted.
class CentralPilotAccountGrant {
  const CentralPilotAccountGrant._({
    required this.objectId,
    required this.issued,
    required this.expires,
    required this.code,
  });
  final String objectId;
  final int issued;
  final int expires;
  final String code;
  static const issuer = 'skolary-pilot-account-grant-v1';
  static bool _guid(String value) =>
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
          .hasMatch(value);

  static Future<CentralPilotAccountGrant?> verify({
    required String code,
    required String authorityPin,
    List<String> additionalPins = const [],
    required String tenant,
    required String objectId,
    required DateTime now,
  }) async {
    try {
      final tid = tenant.toLowerCase(), oid = objectId.toLowerCase();
      if (!_guid(tid) ||
          !_guid(oid) ||
          code.length > 4096 ||
          !CentralPilotLicense.validKeyring(authorityPin, additionalPins)) {
        return null;
      }
      final parts = code.trim().split('.');
      if (parts.length != 2) return null;
      final raw = CentralPilotLicense.decode(parts[0], 3500);
      final signature = CentralPilotLicense.decode(parts[1], 86);
      if (signature.length != 64) return null;
      final payload = jsonDecode(utf8.decode(raw));
      if (payload is! Map<String, dynamic> ||
          payload.length != 7 ||
          payload['v'] != 3 ||
          payload['issuer'] != issuer ||
          payload['tenant'] != tid ||
          payload['oid'] != oid ||
          payload['id'] is! String ||
          CentralPilotLicense.decode(payload['id'] as String, 22).length !=
              16) {
        return null;
      }
      final issued = payload['issued'], expires = payload['expires'];
      final current = now.toUtc().millisecondsSinceEpoch;
      if (issued is! int ||
          expires is! int ||
          issued < 0 ||
          issued > current + CentralPilotLicense._clockTolerance ||
          expires <= current ||
          expires <= issued ||
          expires - issued > Duration.millisecondsPerDay) {
        return null;
      }
      for (final pin in [authorityPin, ...additionalPins]) {
        if (await Ed25519().verify(
          raw,
          signature: Signature(
            signature,
            publicKey: SimplePublicKey(
              CentralPilotLicense.decode(pin, 43),
              type: KeyPairType.ed25519,
            ),
          ),
        )) {
          return CentralPilotAccountGrant._(
            objectId: oid,
            issued: issued,
            expires: expires,
            code: code.trim(),
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

/// A complete point-in-time registry signed by a pinned authority key.
/// Verification is read-only and never authorizes or restores a workspace.
class CentralPilotRegistrySnapshot {
  CentralPilotRegistrySnapshot._(
    this.payload,
    this.signature,
    this.createdAt,
    this.count,
  );
  final String payload;
  final String signature;
  final DateTime createdAt;
  final int count;
  static const domain = 'skolary-pilot-registry-backup-v1';
  static const maxPayloadCharacters = 512 * 1024;

  Map<String, String> toJson() => {'payload': payload, 'signature': signature};

  static Future<CentralPilotRegistrySnapshot?> verify({
    required Object? envelope,
    required String authorityPin,
    List<String> additionalPins = const [],
    required String tenant,
    required DateTime now,
    String? expectedRequest,
  }) async {
    try {
      if (!CentralPilotLicense.validKeyring(authorityPin, additionalPins) ||
          envelope is! Map<String, dynamic> ||
          envelope.length != 2 ||
          envelope['payload'] is! String ||
          envelope['signature'] is! String) {
        return null;
      }
      final payload = envelope['payload'] as String;
      final signature = envelope['signature'] as String;
      final raw = CentralPilotLicense.decode(payload, maxPayloadCharacters);
      final sig = CentralPilotLicense.decode(signature, 86);
      if (sig.length != 64) return null;
      final data = jsonDecode(utf8.decode(raw));
      if (data is! Map<String, dynamic> ||
          data.length != 8 ||
          ![1, 2, 3, 4].contains(data['v']) ||
          data['domain'] != domain ||
          data['tenant'] != tenant ||
          data['capacity'] != 100 ||
          data['signer'] is! String ||
          data['request'] is! String ||
          data['created'] is! int ||
          data['records'] is! List) {
        return null;
      }
      final signer = data['signer'] as String;
      if (![authorityPin, ...additionalPins].contains(signer)) return null;
      final request = data['request'] as String;
      if (CentralPilotLicense.decode(request, 22).length != 16 ||
          (expectedRequest != null && request != expectedRequest)) {
        return null;
      }
      final created = data['created'] as int;
      final delta = now.toUtc().millisecondsSinceEpoch - created;
      if (created < 0 ||
          delta < -300000 ||
          (expectedRequest != null && delta > 300000)) {
        return null;
      }
      if (!await Ed25519().verify(
        raw,
        signature: Signature(
          sig,
          publicKey: SimplePublicKey(
            CentralPilotLicense.decode(signer, 43),
            type: KeyPairType.ed25519,
          ),
        ),
      )) {
        return null;
      }
      final records = data['records'] as List;
      if (records.length > 100) return null;
      final seen = <String>{};
      final seenObjects = <String>{};
      final createdAt = DateTime.fromMillisecondsSinceEpoch(
        created,
        isUtc: true,
      );
      for (var index = 0; index < records.length; index++) {
        final row = records[index];
        if (row is! Map<String, dynamic> || row['seat'] != index + 1) {
          return null;
        }
        if (data['v'] != 1 && row.length == 2 && row['erased'] == true) {
          continue;
        }
        final bound = row.containsKey('oid');
        if (bound &&
            (![3, 4].contains(data['v']) ||
                row['oid'] is! String ||
                !CentralPilotAccountGrant._guid(row['oid'] as String) ||
                !seenObjects.add(row['oid'] as String))) {
          return null;
        }
        if (row.length != (bound ? 6 : 5) + (data['v'] == 4 ? 1 : 0) ||
            (data['v'] == 4 && row['approved'] is! bool) ||
            row['email'] is! String ||
            row['license'] is! String) {
          return null;
        }
        final email = row['email'] as String;
        if (!seen.add(email)) return null;
        final record = await CentralPilotLicense.verify(
          code: row['license'] as String,
          authorityPin: authorityPin,
          additionalPins: additionalPins,
          tenant: tenant,
          email: email,
          now: createdAt,
          requireActive: false,
        );
        if (record == null ||
            record.issued != row['issued'] ||
            record.expires != row['expires'] ||
            record.issued > created) {
          return null;
        }
      }
      return CentralPilotRegistrySnapshot._(
        payload,
        signature,
        createdAt,
        records.length,
      );
    } catch (_) {
      return null;
    }
  }
}

/// A verified v1 record may be enrolled only by the authorized owner.
/// This verifier is never used to authorize a tester workspace.
class LegacyPilotLicense {
  static Future<({int issued, int expires})?> verify({
    required String code,
    required String ownerPin,
    required String tenant,
    required String email,
    required DateTime now,
    bool requireActive = true,
  }) async {
    try {
      if (code.length > 1200 ||
          !CentralPilotLicense.validPin(ownerPin) ||
          !CentralPilotLicense.validEmail(email)) {
        return null;
      }
      final parts = code.split('.');
      if (parts.length != 2) return null;
      final raw = CentralPilotLicense.decode(parts[0], 1024);
      final signature = CentralPilotLicense.decode(parts[1], 86);
      if (signature.length != 64) return null;
      final payload = jsonDecode(utf8.decode(raw));
      if (payload is! Map<String, dynamic> ||
          payload.length != 6 ||
          payload['v'] != 1 ||
          payload['tenant'] != tenant ||
          payload['email'] != email ||
          payload['id'] is! String ||
          CentralPilotLicense.decode(payload['id'] as String, 22).length !=
              16) {
        return null;
      }
      final issued = payload['issued'];
      final expires = payload['expires'];
      final current = now.toUtc().millisecondsSinceEpoch;
      if (issued is! int ||
          expires is! int ||
          issued < 0 ||
          issued > current ||
          expires <= issued ||
          expires - issued > 365 * Duration.millisecondsPerDay ||
          (requireActive && expires <= current)) {
        return null;
      }
      final valid = await Ed25519().verify(
        raw,
        signature: Signature(
          signature,
          publicKey: SimplePublicKey(
            CentralPilotLicense.decode(ownerPin, 43),
            type: KeyPairType.ed25519,
          ),
        ),
      );
      return valid ? (issued: issued, expires: expires) : null;
    } catch (_) {
      return null;
    }
  }
}

/// Admin-only protocol adapter. Never transports the private owner key or a
/// Microsoft Graph token. No offline writes, redirects or local fallback.
class CentralPilotAdminClient {
  CentralPilotAdminClient({
    required this.endpoint,
    required this.tenant,
    required this.ownerPin,
    required this.authorityPin,
    List<String> additionalPins = const [],
    this.client,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now,
       additionalPins = List.unmodifiable(additionalPins) {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.path != '/v1/admin/execute' ||
        !CentralPilotLicense.validPin(ownerPin) ||
        !CentralPilotLicense.validKeyring(authorityPin, additionalPins) ||
        [authorityPin, ...additionalPins].contains(ownerPin)) {
      throw StateError('Die zentrale Freigabe ist nicht konfiguriert.');
    }
  }

  final Uri endpoint;
  final String tenant;
  final String ownerPin;
  final String authorityPin;
  final List<String> additionalPins;
  final http.Client? client;
  final DateTime Function() clock;

  static const _domain = 'skolary-pilot-admin-v1';
  static const maximumUsers = 100;
  static const _maximumResponse = 256 * 1024;
  static const _timeout = Duration(seconds: 15);

  Future<ProductAnalyticsSummary> analyticsSummary(
    SimpleKeyPair key, {
    int days = 7,
    bool extended = false,
    bool snapshot = false,
  }) async {
    final range = snapshot && days == 365 ? days : analyticsRange(days);
    final raw = await _execute(
      key,
      snapshot
          ? 'analytics_activity_v4'
          : extended
          ? 'analytics_activity'
          : 'analytics_dashboard',
      null,
      range,
    );
    final summary = ProductAnalyticsSummary.fromJson(raw);
    if (summary.days != days) {
      throw const FormatException('Analytics range mismatch');
    }
    return summary;
  }

  Future<List<ProductAnalyticsAccount>> analyticsAccounts(
    SimpleKeyPair key, {
    int days = 7,
  }) async => decodeProductAnalyticsAccounts(
    await _execute(key, 'analytics_accounts', null, analyticsRange(days)),
    days: days,
  );

  Future<List<ProductAnalyticsDevice>> analyticsDevices(
    SimpleKeyPair key,
    ProductAnalyticsAccount account, {
    int days = 7,
  }) async => decodeProductAnalyticsDevices(
    await _execute(key, 'analytics_devices', account.email, [
      account.oid,
      analyticsRange(days),
    ], maximumResponse: 1024 * 1024),
    account,
    days: days,
  );

  Future<Map<String, ({String oid, ProductAnalyticsChoice choice})>>
  analyticsRoster(SimpleKeyPair key) async {
    final raw = await _execute(key, 'analytics_roster', null, null);
    final items = raw['accounts'];
    if (raw.length != 2 ||
        raw['v'] != 1 ||
        items is! List ||
        items.length > 100) {
      throw const FormatException('Analytics roster');
    }
    final result = <String, ({String oid, ProductAnalyticsChoice choice})>{};
    final oids = <String>{};
    for (final item in items) {
      if (item is! Map || item.length != 7) {
        throw const FormatException('Analytics roster');
      }
      final email = item['email'], oid = item['oid'];
      if (email is! String ||
          email.length > 254 ||
          email != email.trim().toLowerCase() ||
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
          oid is! String ||
          !RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
          ).hasMatch(oid) ||
          result.containsKey(email) ||
          !oids.add(oid)) {
        throw const FormatException('Analytics roster identity');
      }
      result[email] = (
        oid: oid,
        choice: ProductAnalyticsChoice.fromJson({
          'v': item['v'],
          'available': item['available'],
          'enabled': item['enabled'],
          'revision': item['revision'],
          'retentionDays': item['retentionDays'],
        }),
      );
    }
    return Map.unmodifiable(result);
  }

  Future<ProductAnalyticsChoice> ownerAnalyticsChoice(
    SimpleKeyPair key,
    String email,
    String oid,
  ) async => ProductAnalyticsChoice.fromJson(
    await _execute(key, 'analytics_owner_choice_v2', email, oid),
  );

  Future<void> eraseAnalyticsConfirmed(
    SimpleKeyPair key,
    String email,
    String oid,
    String revision,
  ) async {
    final raw = await _execute(key, 'analytics_erase_confirmed', email, [
      oid,
      revision,
    ]);
    if (raw.length != 3 ||
        raw['v'] != 1 ||
        raw['erased'] != true ||
        raw['enabled'] != false) {
      throw StateError('Analytics erasure not verified');
    }
  }

  Future<({bool recorded, bool enabled})> confirmPriorAnalyticsConsent(
    SimpleKeyPair key,
    String email,
    String oid,
    String? expectedRevision, {
    bool basicOnly = false,
  }) async {
    final raw = await _execute(
      key,
      basicOnly ? 'analytics_confirm_prior' : 'analytics_confirm_prior_v2',
      email,
      [oid, expectedRevision],
    );
    if (raw.length != 3 ||
        raw['v'] != 1 ||
        raw['recorded'] is! bool ||
        raw['enabled'] is! bool ||
        (raw['recorded'] == true && raw['enabled'] != true)) {
      throw const FormatException('Analytics consent receipt');
    }
    return (recorded: raw['recorded'] as bool, enabled: raw['enabled'] as bool);
  }

  Future<AnalyticsArchiveStatus> archiveStatus(SimpleKeyPair key) async =>
      AnalyticsArchiveStatus.fromJson(
        await _execute(key, 'analytics_archive_status', null, null),
        clock(),
      );

  Future<AnalyticsArchiveDay> archiveDay(SimpleKeyPair key, int day) async =>
      AnalyticsArchiveDay.decode(
        jsonEncode(
          await _execute(
            key,
            'analytics_archive_day',
            null,
            day,
            maximumResponse: analyticsArchiveMaxBytes,
          ),
        ),
        day,
      );

  Future<Map<String, dynamic>> archiveKeys(SimpleKeyPair key, int day) =>
      _execute(key, 'analytics_archive_keys', null, day);

  Future<({bool recorded, bool enabled})> confirmArchiveConsent(
    SimpleKeyPair key,
    String email,
    String oid,
    String? revision,
  ) async {
    final raw = await _execute(key, 'analytics_confirm_prior_v3', email, [
      oid,
      revision,
    ]);
    if (raw.length != 3 ||
        raw['v'] != 1 ||
        raw['recorded'] is! bool ||
        raw['enabled'] != true) {
      throw const FormatException('Archive consent receipt');
    }
    return (recorded: raw['recorded'] as bool, enabled: true);
  }

  Future<List<CentralPilotLicense>> list(SimpleKeyPair key) async =>
      (await listState(key)).records;

  Future<({List<CentralPilotLicense> records, int consumed})> listState(
    SimpleKeyPair key,
  ) async {
    final result = await _execute(key, 'list', null, null);
    final users = result['users'];
    final count = result['count'];
    final erased = result.containsKey('erased') ? result['erased'] : 0;
    if (result['capacity'] != maximumUsers ||
        count is! int ||
        users is! List ||
        erased is! int ||
        erased < 0 ||
        count != users.length + erased ||
        count < 0 ||
        count > maximumUsers) {
      throw StateError('Die zentrale Einladungsliste ist ungueltig.');
    }
    final records = <CentralPilotLicense>[];
    final seen = <String>{};
    for (final item in users) {
      final record = await _record(item, requireActive: false);
      if (!seen.add(record.email)) {
        throw StateError('Die zentrale Einladungsliste ist mehrdeutig.');
      }
      records.add(record);
    }
    records.sort((a, b) => a.email.compareTo(b.email));
    return (records: records, consumed: count);
  }

  Future<({List<CentralPilotLicense> records, int consumed, int revision})>
  approvalState(SimpleKeyPair key, {bool directoryApprovals = false}) async {
    final result = await _execute(key, 'approval_list', null, null);
    final users = result['users'];
    final count = result['count'];
    final revision = result['revision'];
    if (result['capacity'] != maximumUsers ||
        users is! List ||
        count is! int ||
        count != users.length ||
        count < 0 ||
        count > maximumUsers ||
        revision is! int ||
        revision < 0) {
      throw StateError('Die Freigabeliste ist ungültig.');
    }
    final records = <CentralPilotLicense>[];
    final seen = <String>{};
    final seenObjects = <String>{};
    for (final item in users) {
      final record = await _record(
        item,
        requireActive: false,
        approvalRecord: true,
        directoryRecord: directoryApprovals,
      );
      if (!seen.add(record.email) ||
          (record.objectId != null && !seenObjects.add(record.objectId!))) {
        throw StateError('Die Freigabeliste ist mehrdeutig.');
      }
      records.add(record);
    }
    records.sort((a, b) => a.email.compareTo(b.email));
    return (records: records, consumed: count, revision: revision);
  }

  Future<CentralPilotLicense> approve(
    SimpleKeyPair key,
    String email,
    int revision,
  ) async {
    if (!CentralPilotLicense.validEmail(email) || revision < 0) {
      throw const FormatException('Ungültige Freigabedaten.');
    }
    final record = await _record(
      await _execute(key, 'approve', email, revision),
      requireActive: false,
      approvalRecord: true,
    );
    if (record.email != email || !record.approved) {
      throw StateError('Die Freigabe wurde nicht bestätigt.');
    }
    return record;
  }

  Future<CentralPilotLicense> approveDirectory(
    SimpleKeyPair key,
    PilotDirectoryAccount account,
    int revision,
  ) async {
    if (account.tenantId != tenant ||
        !PilotDirectoryLookup.validObjectId(account.objectId) ||
        !CentralPilotLicense.validEmail(account.userPrincipalName) ||
        revision < 0) {
      throw const FormatException('Ungültige Kontozuordnung.');
    }
    final record = await _record(
      await _execute(key, 'approve_directory', account.userPrincipalName, [
        revision,
        account.objectId,
      ]),
      requireActive: false,
      approvalRecord: true,
      directoryRecord: true,
    );
    if (!record.approved ||
        record.email != account.userPrincipalName ||
        record.objectId != account.objectId) {
      throw StateError('Die Kontofreigabe wurde nicht bestätigt.');
    }
    return record;
  }

  Future<bool> revoke(SimpleKeyPair key, String email, int revision) async {
    if (!CentralPilotLicense.validEmail(email) || revision < 0) {
      throw const FormatException('Ungültige Freigabedaten.');
    }
    final result = await _execute(key, 'revoke', email, revision);
    if (result.length != 1 || result['revoked'] is! bool) {
      throw StateError('Der Widerruf wurde nicht bestätigt.');
    }
    return result['revoked'] as bool;
  }

  Future<bool> erase(SimpleKeyPair key, CentralPilotLicense record) async {
    if (!CentralPilotLicense.validEmail(record.email)) {
      throw const FormatException('Ungueltige Freigabedaten.');
    }
    final digest = await Sha256().hash(utf8.encode(record.code));
    final result = await _execute(
      key,
      'erase',
      record.email,
      CentralPilotLicense.encode(digest.bytes),
    );
    if (result.length != 1 || result['erased'] is! bool) {
      throw StateError('Die Loeschung konnte nicht bestaetigt werden.');
    }
    return result['erased'] as bool;
  }

  Future<CentralPilotLicense> issue(
    SimpleKeyPair key,
    String email,
    int days,
  ) async {
    if (!CentralPilotLicense.validEmail(email) || days < 1 || days > 365) {
      throw const FormatException('Ungueltige Freigabedaten.');
    }
    final record = await _record(
      await _execute(key, 'issue', email, days),
      requireActive: true,
    );
    if (record.email != email) {
      throw StateError('Die zentrale Freigabe passt nicht zum Empfaenger.');
    }
    return record;
  }

  Future<CentralPilotLicense> migrate(
    SimpleKeyPair key,
    String email,
    String legacyCode,
  ) async {
    final original = await LegacyPilotLicense.verify(
      code: legacyCode,
      ownerPin: ownerPin,
      tenant: tenant,
      email: email,
      now: clock(),
    );
    if (original == null) throw StateError('Die alte Einladung ist ungueltig.');
    final record = await _record(
      await _execute(key, 'migrate', email, legacyCode),
      requireActive: true,
    );
    if (record.email != email || record.expires < original.expires) {
      throw StateError('Die uebernommene Freigabe ist ungueltig.');
    }
    return record;
  }

  Future<CentralPilotRegistrySnapshot> snapshot(
    SimpleKeyPair key, {
    bool accountApprovals = false,
  }) async {
    final id = _requestId();
    final result = await _execute(
      key,
      accountApprovals ? 'approval_snapshot' : 'snapshot',
      null,
      null,
      requestId: id,
      maximumResponse: 768 * 1024,
    );
    final checked = await CentralPilotRegistrySnapshot.verify(
      envelope: result,
      authorityPin: authorityPin,
      additionalPins: additionalPins,
      tenant: tenant,
      now: clock(),
      expectedRequest: id,
    );
    if (checked == null) {
      throw StateError('Die Registry-Sicherung konnte nicht geprueft werden.');
    }
    return checked;
  }

  Future<CentralPilotLicense> _record(
    Object? data, {
    required bool requireActive,
    bool approvalRecord = false,
    bool directoryRecord = false,
  }) async {
    if (data is! Map<String, dynamic> ||
        data['email'] is! String ||
        data['license'] is! String) {
      throw StateError('Die zentrale Freigabe ist ungueltig.');
    }
    final record = await CentralPilotLicense.verify(
      code: data['license'] as String,
      authorityPin: authorityPin,
      additionalPins: additionalPins,
      tenant: tenant,
      email: data['email'] as String,
      now: clock(),
      requireActive: requireActive,
    );
    if (record == null ||
        data['issued'] != record.issued ||
        data['expires'] != record.expires) {
      throw StateError('Die zentrale Freigabe konnte nicht geprueft werden.');
    }
    if (!approvalRecord) return record;
    if (data['approved'] is! bool) {
      throw StateError('Der Freigabestatus fehlt.');
    }
    final oid = directoryRecord ? data['oid'] : null;
    if (directoryRecord &&
        (!data.containsKey('oid') ||
            (oid != null &&
                (oid is! String ||
                    !PilotDirectoryLookup.validObjectId(oid))))) {
      throw StateError('Die Kontozuordnung ist ungültig.');
    }
    return CentralPilotLicense(
      email: record.email,
      issued: record.issued,
      expires: record.expires,
      code: record.code,
      approved: data['approved'] as bool,
      objectId: oid as String?,
    );
  }

  Future<Map<String, dynamic>> _execute(
    SimpleKeyPair key,
    String operation,
    String? email,
    Object? argument, {
    String? requestId,
    int maximumResponse = _maximumResponse,
    int? originalTimestamp,
  }) async {
    final ownerPublic = await key.extractPublicKey();
    if (CentralPilotLicense.encode(ownerPublic.bytes) != ownerPin) {
      throw StateError('Der lokale Admin-Schluessel stimmt nicht ueberein.');
    }
    final id = requestId ?? _requestId();
    final timestamp =
        originalTimestamp ?? clock().toUtc().millisecondsSinceEpoch;
    final raw = utf8.encode(
      jsonEncode([
        1,
        _domain,
        tenant,
        operation,
        id,
        timestamp,
        email,
        argument,
      ]),
    );
    final signed = await Ed25519().sign(raw, keyPair: key);
    final body = jsonEncode({
      'payload': CentralPilotLicense.encode(raw),
      'signature': CentralPilotLicense.encode(signed.bytes),
    });
    final transport = client ?? http.Client();
    try {
      final request = http.Request('POST', endpoint)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers['Content-Type'] = 'application/json'
        ..headers['Accept'] = 'application/json'
        ..headers['Cache-Control'] = 'no-store'
        ..body = body;
      final response = await transport.send(request).timeout(_timeout);
      final length = response.contentLength;
      if (length != null && length > maximumResponse) {
        throw const _CentralResponseFailure(
          'Die zentrale Antwort ist zu gross.',
        );
      }
      final responseBytes = await _collect(
        response.stream,
        maximumResponse,
      ).timeout(_timeout);
      if ((operation == 'analytics_activity' ||
              (operation == 'analytics_activity_v4' && argument != 365)) &&
          (response.statusCode == 400 || response.statusCode == 403)) {
        // The v2 worker rejects unknown commands and expired timestamps
        // with the same code. Preserve the signed time so an expired request
        // cannot become valid by falling back. Never retry a denied signature.
        Object? rejection;
        try {
          rejection = jsonDecode(utf8.decode(responseBytes));
        } on FormatException {
          // An intermediary error page is not evidence of a protocol mismatch.
        }
        if (rejection is Map &&
            rejection.length == 1 &&
            ((response.statusCode == 403 &&
                    rejection['error'] == 'invalid_or_expired_command') ||
                (response.statusCode == 400 &&
                    rejection['error'] == 'unsupported_operation'))) {
          return await _execute(
            key,
            'analytics_dashboard',
            null,
            argument,
            originalTimestamp: timestamp,
          );
        }
      }
      if (response.statusCode != 200) {
        if (operation.startsWith('analytics_')) {
          throw _CentralResponseFailure(switch (response.statusCode) {
            401 || 403 => 'Owner-Anfrage abgelehnt. Kontobindung, Schlüssel und Systemzeit prüfen.',
            400 || 404 => 'Analytics-Schnittstelle nicht unterstützt.',
            429 => 'Zu viele Anfragen. Bitte später erneut versuchen.',
            _ => 'Analytics-Dienst nicht verfügbar.',
          });
        }
        // Only fixed, reviewed error text. Never display response bodies,
        // bearer invitations, signed requests or server diagnostics.
        if (response.statusCode == 409) {
          throw const _CentralResponseFailure(
            'Zentrale Freigabe abgelehnt: Limit oder Konflikt.',
          );
        }
        throw const _CentralResponseFailure(
          'Die zentrale Freigabe wurde abgelehnt.',
        );
      }
      final decoded = jsonDecode(utf8.decode(responseBytes));
      if (decoded is! Map<String, dynamic> ||
          decoded['result'] is! Map<String, dynamic>) {
        throw const _CentralResponseFailure(
          'Die zentrale Antwort ist ungueltig.',
        );
      }
      return decoded['result'] as Map<String, dynamic>;
    } on _CentralResponseFailure catch (error) {
      throw StateError(error.message);
    } catch (error) {
      if (operation.startsWith('analytics_')) {
        throw StateError(
          error is FormatException
              ? 'Ungültige Analytics-Antwort.'
              : 'Analytics-Dienst nicht erreichbar.',
        );
      }
      throw StateError(
        'Zentrale Freigabe nicht erreichbar oder unbestaetigt. '
        'Aktualisiere die Liste; es erfolgt keine lokale Ausstellung.',
      );
    } finally {
      if (client == null) transport.close();
    }
  }

  static String _requestId() {
    final random = Random.secure();
    return CentralPilotLicense.encode(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
  }

  static Future<List<int>> _collect(
    Stream<List<int>> stream,
    int maximumResponse,
  ) async {
    final result = <int>[];
    await for (final chunk in stream) {
      if (result.length + chunk.length > maximumResponse) {
        throw const _CentralResponseFailure(
          'Die zentrale Antwort ist zu gross.',
        );
      }
      result.addAll(chunk);
    }
    return result;
  }
}

class _CentralResponseFailure implements Exception {
  const _CentralResponseFailure(this.message);
  final String message;
}
