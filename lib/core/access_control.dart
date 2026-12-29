import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'central_pilot_authority.dart';
import 'central_pilot_registry_backup.dart';
import 'microsoft_auth.dart';
import 'pilot_directory_lookup.dart';
import 'pilot_grant_renewal.dart';
import 'product_analytics.dart';
import 'product_analytics_choice.dart';
import 'product_analytics_archive.dart';

class _TemporaryAdmissionUnavailable extends StateError {
  _TemporaryAdmissionUnavailable() : super('Admission temporarily unavailable');
}

class IssuedAccess {
  const IssuedAccess({
    required this.email,
    required this.issuedAt,
    required this.expiresAt,
    required this.license,
    this.approved = false,
    this.objectId,
  });

  final String email;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final String license;
  final bool approved;
  final String? objectId;

  Map<String, dynamic> toJson() => {
    'email': email,
    'issued': issuedAt.toUtc().millisecondsSinceEpoch,
    'expires': expiresAt.toUtc().millisecondsSinceEpoch,
    'license': license,
  };

  factory IssuedAccess.fromJson(Map<String, dynamic> json) {
    return IssuedAccess(
      email: json['email'] as String,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(
        json['issued'] as int,
        isUtc: true,
      ),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        json['expires'] as int,
        isUtc: true,
      ),
      license: json['license'] as String,
    );
  }
}

class AccessControl {
  AccessControl({
    SharedPreferencesAsync? preferences,
    FlutterSecureStorage? secureStorage,
    this.centralHttpClient,
    DateTime Function()? grantClock,
  }) : _prefs = preferences ?? SharedPreferencesAsync(),
       _secure = secureStorage ?? const FlutterSecureStorage(),
       _grantClock = grantClock ?? DateTime.now;

  static const bool testerBuild = bool.fromEnvironment('SKOLARY_TESTER_BUILD');

  static const String adminEmail = String.fromEnvironment(
    'JSTUDIOS_ADMIN_EMAIL',
  );

  // Nicht geheim: Der Public Key wird in den Build eingebaut.
  static const String trustedPublicKey = String.fromEnvironment(
    'JSTUDIOS_PUBLIC_KEY',
  );

  // Die stabile Entra-Objekt-ID des Administrators.
  static const String adminObjectId = String.fromEnvironment(
    'JSTUDIOS_ADMIN_OBJECT_ID',
  );

  // Deliberately off in existing release lanes until a real, reviewed
  // authority and separate public pin are provisioned.
  static const bool centralAuthorityEnabled = bool.fromEnvironment(
    'SKOLARY_CENTRAL_AUTHORITY_ENABLED',
  );
  static const String centralAuthorityPublicKey = String.fromEnvironment(
    'SKOLARY_CENTRAL_AUTHORITY_PUBLIC_KEY',
  );
  static const String centralAuthorityAdditionalPublicKeys =
      String.fromEnvironment(
        'SKOLARY_CENTRAL_AUTHORITY_ADDITIONAL_PUBLIC_KEYS',
      );
  static const String centralAuthorityEndpoint = String.fromEnvironment(
    'SKOLARY_CENTRAL_AUTHORITY_ENDPOINT',
  );

  static const String admissionApiId = String.fromEnvironment(
    'SKOLARY_ADMISSION_API_ID',
  );
  static bool get accountAdmissionEnabled =>
      centralAuthorityEnabled && admissionApiId.isNotEmpty;

  static bool get directoryAdmissionEnabled =>
      accountAdmissionEnabled &&
      const bool.fromEnvironment('SKOLARY_ADMISSION_DIRECTORY_ENABLED');

  static const int maximumUsers = 100;

  static const String _privateKeyName = 'jstudios.ed25519.admin.private.v1';

  static const String _registryName = 'jstudios.admin.issued.v1';

  // Serialize local read/modify/write across instances in this isolate.
  // This is NOT a cross-process or cross-device authorization boundary.
  static Future<void> _issuanceTail = Future<void>.value();

  final SharedPreferencesAsync _prefs;
  final FlutterSecureStorage _secure;
  final Ed25519 _algorithm = Ed25519();
  final http.Client? centralHttpClient;
  final DateTime Function() _grantClock;

  static List<String> get _additionalAuthorityPins =>
      centralAuthorityAdditionalPublicKeys.isEmpty
      ? const []
      : centralAuthorityAdditionalPublicKeys.split(',');

  bool get hasTrustedPublicKey => centralAuthorityEnabled
      ? CentralPilotLicense.validKeyring(
              centralAuthorityPublicKey,
              _additionalAuthorityPins,
            ) &&
            ![
              centralAuthorityPublicKey,
              ..._additionalAuthorityPins,
            ].contains(trustedPublicKey)
      : trustedPublicKey.isNotEmpty;

  CentralPilotAdminClient _centralClient() => CentralPilotAdminClient(
    endpoint: Uri.parse(centralAuthorityEndpoint),
    tenant: MicrosoftAuthService.tenantId,
    ownerPin: trustedPublicKey,
    authorityPin: centralAuthorityPublicKey,
    additionalPins: _additionalAuthorityPins,
    client: centralHttpClient,
  );

  IssuedAccess _centralRecord(CentralPilotLicense record) => IssuedAccess(
    email: record.email,
    issuedAt: DateTime.fromMillisecondsSinceEpoch(record.issued, isUtc: true),
    expiresAt: DateTime.fromMillisecondsSinceEpoch(record.expires, isUtc: true),
    license: record.code,
    approved: record.approved,
    objectId: record.objectId,
  );

  static bool get hasConfiguredAdminId =>
      !testerBuild && adminObjectId.isNotEmpty;

  static String normalizeEmail(String email) => email.trim().toLowerCase();

  static bool isAdmin(MicrosoftUser user) {
    if (testerBuild) return false;
    if (user.tenantId.toLowerCase() !=
        MicrosoftAuthService.tenantId.toLowerCase()) {
      return false;
    }

    // Produktive Identitaetspruefung:
    // unabhaengig von Anzeigename und E-Mail.
    if (hasConfiguredAdminId) {
      return user.id.toLowerCase() == adminObjectId.toLowerCase();
    }

    // Nur Bootstrap fuer lokale Debug-Entwicklung.
    // In Release-Builds ohne Admin-ID kein Adminzugang.
    if (kReleaseMode) return false;

    return adminEmail.trim().isNotEmpty &&
        normalizeEmail(user.email) == normalizeEmail(adminEmail);
  }

  String _encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

  List<int> _decode(String value) =>
      base64Url.decode(base64Url.normalize(value));

  String _licenseStorageKey(MicrosoftUser user) {
    return 'jstudios.access.${user.tenantId}.${user.id}';
  }

  Future<SimpleKeyPair?> _readAdminKey() async {
    final stored = await _secure.read(key: _privateKeyName);

    if (stored == null) return null;

    final bytes = _decode(stored);

    if (bytes.length != 32) {
      throw StateError('Der gespeicherte private Schluessel ist ungueltig.');
    }

    return _algorithm.newKeyPairFromSeed(bytes);
  }

  Future<String?> localPublicKey(MicrosoftUser admin) async {
    if (kIsWeb || !isAdmin(admin)) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final keyPair = await _readAdminKey();

    if (keyPair == null) return null;

    try {
      final publicKey = await keyPair.extractPublicKey();
      return _encode(publicKey.bytes);
    } finally {
      keyPair.destroy();
    }
  }

  Future<String> createAdminKey(MicrosoftUser admin) async {
    if (kIsWeb || !isAdmin(admin)) {
      throw StateError('Keine Administratorberechtigung.');
    }

    final existing = await localPublicKey(admin);

    if (existing != null) return existing;

    if (trustedPublicKey.isNotEmpty) {
      throw StateError(
        'Dieser Build besitzt bereits einen festen '
        'Pruefschluessel. Importiere den passenden '
        'privaten Schluessel aus deiner Sicherung.',
      );
    }

    final keyPair = await _algorithm.newKeyPair();

    try {
      final privateBytes = await keyPair.extractPrivateKeyBytes();
      final publicKey = await keyPair.extractPublicKey();

      await _secure.write(key: _privateKeyName, value: _encode(privateBytes));

      return _encode(publicKey.bytes);
    } finally {
      keyPair.destroy();
    }
  }

  Future<void> restoreAdminKey(MicrosoftUser admin, String backup) async {
    if (kIsWeb || !isAdmin(admin)) {
      throw StateError('Keine Administratorberechtigung.');
    }

    final privateBytes = _decode(backup.trim());

    if (privateBytes.length != 32) {
      throw const FormatException(
        'Der private Schluessel muss 32 Bytes enthalten.',
      );
    }

    final keyPair = await _algorithm.newKeyPairFromSeed(privateBytes);

    try {
      final publicKey = await keyPair.extractPublicKey();
      final encodedPublicKey = _encode(publicKey.bytes);

      if (trustedPublicKey.isNotEmpty && encodedPublicKey != trustedPublicKey) {
        throw StateError(
          'Dieser Schluessel passt nicht zum '
          'fest eingebauten Pruefschluessel.',
        );
      }

      await _secure.write(key: _privateKeyName, value: _encode(privateBytes));
    } finally {
      keyPair.destroy();
    }
  }

  Future<String> exportPrivateKey(MicrosoftUser admin) async {
    if (kIsWeb || !isAdmin(admin)) {
      throw StateError('Keine Administratorberechtigung.');
    }

    final value = await _secure.read(key: _privateKeyName);

    if (value == null) {
      throw StateError('Noch kein Admin-Schluessel vorhanden.');
    }

    return value;
  }

  Future<List<IssuedAccess>> issuedLicenses(MicrosoftUser admin) async =>
      (await issuedRegistryState(admin)).records;

  Future<({List<IssuedAccess> records, int consumed, int? revision})>
  issuedRegistryState(MicrosoftUser admin) async {
    if (kIsWeb || !isAdmin(admin)) {
      throw StateError('Keine Administratorberechtigung.');
    }
    if (centralAuthorityEnabled) {
      final key = await _readAdminKey();
      if (key == null) throw StateError('Admin-Schluessel fehlt.');
      try {
        if (accountAdmissionEnabled) {
          final state = await _centralClient().approvalState(
            key,
            directoryApprovals: directoryAdmissionEnabled,
          );
          return (
            records: state.records.map(_centralRecord).toList(),
            consumed: state.consumed,
            revision: state.revision,
          );
        }
        final state = await _centralClient().listState(key);
        return (
          records: state.records.map(_centralRecord).toList(),
          consumed: state.consumed,
          revision: null,
        );
      } finally {
        key.destroy();
      }
    }
    final records = await _localIssuedLicenses();
    return (records: records, consumed: records.length, revision: null);
  }

  Future<ProductAnalyticsSummary> ownerAnalytics(
    MicrosoftUser admin, {
    int days = 7,
  }) => _withOwnerAnalyticsKey(
    admin,
    (key) => _centralClient().analyticsSummary(
      key,
      days: days,
      extended: ProductAnalyticsPolicy.extendedAuthority,
      snapshot: ProductAnalyticsPolicy.activityV4,
    ),
  );

  Future<List<ProductAnalyticsAccount>> ownerAnalyticsAccounts(
    MicrosoftUser admin, {
    int days = 7,
  }) => _withOwnerAnalyticsKey(
    admin,
    (key) => _centralClient().analyticsAccounts(key, days: days),
  );

  Future<List<ProductAnalyticsDevice>> ownerAnalyticsDevices(
    MicrosoftUser admin,
    ProductAnalyticsAccount account, {
    int days = 7,
  }) => _withOwnerAnalyticsKey(
    admin,
    (key) => _centralClient().analyticsDevices(key, account, days: days),
  );

  Future<Map<String, ({String oid, ProductAnalyticsChoice choice})>>
  ownerAnalyticsRoster(MicrosoftUser admin) => _withOwnerAnalyticsKey(
    admin,
    (key) => _centralClient().analyticsRoster(key),
  );

  Future<ProductAnalyticsChoice> ownerAnalyticsChoice(
    MicrosoftUser admin,
    IssuedAccess record,
  ) {
    if (!record.approved || record.objectId == null) {
      throw StateError('Account not approved');
    }
    return _withOwnerAnalyticsKey(
      admin,
      (key) => _centralClient().ownerAnalyticsChoice(
        key,
        record.email,
        record.objectId!,
      ),
    );
  }

  Future<void> eraseAnalyticsConfirmed(
    MicrosoftUser admin,
    IssuedAccess record,
    String revision,
  ) {
    if (!record.approved || record.objectId == null) {
      throw StateError('Account not approved');
    }
    return _withOwnerAnalyticsKey(
      admin,
      (key) => _centralClient().eraseAnalyticsConfirmed(
        key,
        record.email,
        record.objectId!,
        revision,
      ),
    );
  }

  Future<({bool recorded, bool enabled})> confirmPriorAnalyticsConsent(
    MicrosoftUser admin,
    IssuedAccess record,
    String? expectedRevision, {
    bool basicOnly = false,
  }) {
    if (!record.approved || record.objectId == null) {
      throw StateError('Account not approved');
    }
    return _withOwnerAnalyticsKey(
      admin,
      (key) => _centralClient().confirmPriorAnalyticsConsent(
        key,
        record.email,
        record.objectId!,
        expectedRevision,
        basicOnly: basicOnly,
      ),
    );
  }

  Future<AnalyticsArchiveStatus> ownerArchiveStatus(MicrosoftUser admin) =>
      _withOwnerAnalyticsKey(
        admin,
        (key) => _centralClient().archiveStatus(key),
      );
  Future<AnalyticsArchiveDay> ownerArchiveDay(MicrosoftUser admin, int day) =>
      _withOwnerAnalyticsKey(
        admin,
        (key) => _centralClient().archiveDay(key, day),
      );
  Future<Map<String, dynamic>> ownerArchiveKeys(MicrosoftUser admin, int day) =>
      _withOwnerAnalyticsKey(
        admin,
        (key) => _centralClient().archiveKeys(key, day),
      );
  Future<({bool recorded, bool enabled})> confirmPriorArchiveConsent(
    MicrosoftUser admin,
    IssuedAccess record,
    String? revision,
  ) {
    if (!record.approved || record.objectId == null) {
      throw StateError('Account not approved');
    }
    return _withOwnerAnalyticsKey(
      admin,
      (key) => _centralClient().confirmArchiveConsent(
        key,
        record.email,
        record.objectId!,
        revision,
      ),
    );
  }

  Future<T> _withOwnerAnalyticsKey<T>(
    MicrosoftUser admin,
    Future<T> Function(SimpleKeyPair) run,
  ) async {
    if (kIsWeb ||
        !isAdmin(admin) ||
        !centralAuthorityEnabled ||
        !directoryAdmissionEnabled ||
        !ProductAnalyticsPolicy.ownerPanelEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schluessel fehlt.');
    try {
      return await run(key);
    } finally {
      key.destroy();
    }
  }

  Future<IssuedAccess> approveAccount(
    MicrosoftUser admin,
    String email,
    int revision,
  ) async {
    if (kIsWeb ||
        !isAdmin(admin) ||
        !accountAdmissionEnabled ||
        directoryAdmissionEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schlüssel fehlt.');
    try {
      return _centralRecord(
        await _centralClient().approve(key, normalizeEmail(email), revision),
      );
    } finally {
      key.destroy();
    }
  }

  Future<IssuedAccess> approveResolvedAccount(
    MicrosoftUser admin,
    PilotDirectoryAccount account,
    int revision,
  ) async {
    if (kIsWeb ||
        !hasConfiguredAdminId ||
        !isAdmin(admin) ||
        !directoryAdmissionEnabled ||
        account.tenantId != admin.tenantId.toLowerCase()) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schlüssel fehlt.');
    try {
      return _centralRecord(
        await _centralClient().approveDirectory(key, account, revision),
      );
    } finally {
      key.destroy();
    }
  }

  Future<bool> revokeAccount(
    MicrosoftUser admin,
    String email,
    int revision,
  ) async {
    if (kIsWeb || !isAdmin(admin) || !accountAdmissionEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schlüssel fehlt.');
    try {
      return await _centralClient().revoke(
        key,
        normalizeEmail(email),
        revision,
      );
    } finally {
      key.destroy();
    }
  }

  Future<bool> eraseCentralLicense(
    MicrosoftUser admin,
    IssuedAccess record,
  ) async {
    if (kIsWeb || !isAdmin(admin) || !centralAuthorityEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schluessel fehlt.');
    try {
      return await _centralClient().erase(
        key,
        CentralPilotLicense(
          email: record.email,
          issued: record.issuedAt.millisecondsSinceEpoch,
          expires: record.expiresAt.millisecondsSinceEpoch,
          code: record.license,
        ),
      );
    } finally {
      key.destroy();
    }
  }

  Future<List<IssuedAccess>> _localIssuedLicenses() async {
    final stored = await _prefs.getStringList(_registryName) ?? [];

    final result = <IssuedAccess>[];
    final emails = <String>{};

    for (final item in stored) {
      try {
        final record = IssuedAccess.fromJson(
          jsonDecode(item) as Map<String, dynamic>,
        );
        if (record.email != normalizeEmail(record.email) ||
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(record.email) ||
            !record.expiresAt.isAfter(record.issuedAt) ||
            record.license.isEmpty ||
            !emails.add(record.email)) {
          throw const FormatException('Invalid registry entry');
        }
        result.add(record);
      } catch (_) {
        // Never silently omit a slot or overwrite a damaged registry.
        throw StateError(
          'Die lokale Einladungsliste ist beschaedigt oder mehrdeutig. '
          'Es werden keine weiteren Einladungen ausgestellt.',
        );
      }
    }

    result.sort((a, b) => a.email.compareTo(b.email));
    return result;
  }

  /// Owner-only, explicit encrypted backup of an authenticated full roster.
  /// No private key or Graph token is serialized, and no server write occurs.
  Future<({Uint8List bytes, int count, DateTime createdAt})>
  createRegistryBackup(MicrosoftUser admin, String password) async {
    if (kIsWeb ||
        !isAdmin(admin) ||
        !centralAuthorityEnabled ||
        !hasTrustedPublicKey) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schluessel fehlt.');
    try {
      final snapshot = await _centralClient().snapshot(
        key,
        accountApprovals: accountAdmissionEnabled,
      );
      final bytes = await CentralPilotRegistryBackupCodec().encode(
        snapshot,
        password,
      );
      return (
        bytes: bytes,
        count: snapshot.count,
        createdAt: snapshot.createdAt,
      );
    } finally {
      key.destroy();
    }
  }

  /// Offline integrity/identity verification only; never restores a roster.
  Future<({int count, DateTime createdAt})> verifyRegistryBackup(
    MicrosoftUser admin,
    Uint8List bytes,
    String password,
  ) async {
    if (kIsWeb ||
        !isAdmin(admin) ||
        !centralAuthorityEnabled ||
        !hasTrustedPublicKey) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final snapshot = await CentralPilotRegistryBackupCodec().decode(
      bytes: bytes,
      password: password,
      authorityPin: centralAuthorityPublicKey,
      additionalPins: _additionalAuthorityPins,
      tenant: MicrosoftAuthService.tenantId,
      now: DateTime.now(),
    );
    return (count: snapshot.count, createdAt: snapshot.createdAt);
  }

  /// Read-only inventory of old invitations on the issuing device.
  Future<List<IssuedAccess>> legacyIssuedLicenses(MicrosoftUser admin) async {
    if (kIsWeb || !isAdmin(admin) || !centralAuthorityEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final records = await _localIssuedLicenses();
    for (final record in records) {
      final original = await LegacyPilotLicense.verify(
        code: record.license,
        ownerPin: trustedPublicKey,
        tenant: MicrosoftAuthService.tenantId,
        email: record.email,
        now: DateTime.now(),
        requireActive: false,
      );
      if (original == null ||
          original.issued != record.issuedAt.millisecondsSinceEpoch ||
          original.expires != record.expiresAt.millisecondsSinceEpoch) {
        throw StateError('Eine lokale Einladung konnte nicht geprueft werden.');
      }
    }
    return records;
  }

  /// Remove an exact local legacy invitation only after an explicit owner
  /// decision. Does not change the central registry or the recipient device.
  Future<bool> forgetLocalLegacy(
    MicrosoftUser admin,
    IssuedAccess record,
  ) async {
    if (kIsWeb || !isAdmin(admin) || !centralAuthorityEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final preceding = _issuanceTail;
    final completed = Completer<void>();
    _issuanceTail = completed.future;
    try {
      await preceding;
      final records = await legacyIssuedLicenses(admin);
      final current = records.where((r) => r.email == record.email).firstOrNull;
      if (current == null) return false;
      if (current.license != record.license) {
        throw StateError('Der lokale Datensatz wurde inzwischen geaendert.');
      }
      await _prefs.setStringList(_registryName, [
        for (final r in records)
          if (r.email != record.email) jsonEncode(r.toJson()),
      ]);
      return true;
    } finally {
      completed.complete();
    }
  }

  /// Explicitly enroll one locally verified legacy record. Never modifies the
  /// local registry, and never authorizes a tester using the old v1 code.
  Future<IssuedAccess> migrateLegacyLicense(
    MicrosoftUser admin,
    IssuedAccess record,
  ) async {
    if (kIsWeb || !isAdmin(admin) || !centralAuthorityEnabled) {
      throw StateError('Keine Administratorberechtigung.');
    }
    final inventory = await legacyIssuedLicenses(admin);
    if (!inventory.any(
          (r) =>
              r.email == record.email &&
              r.license == record.license &&
              r.issuedAt == record.issuedAt &&
              r.expiresAt == record.expiresAt,
        ) ||
        !record.expiresAt.isAfter(DateTime.now())) {
      throw StateError('Die lokale Einladung ist nicht mehr gueltig.');
    }
    final key = await _readAdminKey();
    if (key == null) throw StateError('Admin-Schluessel fehlt.');
    try {
      return _centralRecord(
        await _centralClient().migrate(key, record.email, record.license),
      );
    } finally {
      key.destroy();
    }
  }

  Future<IssuedAccess> issueLicense({
    required MicrosoftUser admin,
    required String email,
    required int validDays,
  }) async {
    if (kIsWeb || !isAdmin(admin)) {
      throw StateError('Keine Administratorberechtigung.');
    }

    final preceding = _issuanceTail;
    final completed = Completer<void>();
    _issuanceTail = completed.future;
    try {
      await preceding;
      return await _issueLicenseLocked(
        admin: admin,
        email: email,
        validDays: validDays,
      );
    } finally {
      // A rejected request must not poison the queue.
      completed.complete();
    }
  }

  Future<IssuedAccess> _issueLicenseLocked({
    required MicrosoftUser admin,
    required String email,
    required int validDays,
  }) async {
    final normalizedEmail = normalizeEmail(email);

    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(normalizedEmail)) {
      throw const FormatException(
        'Bitte eine gueltige E-Mail-Adresse eintragen.',
      );
    }

    if (validDays < 1 || validDays > 365) {
      throw const FormatException(
        'Die Gueltigkeit muss zwischen 1 und 365 Tagen liegen.',
      );
    }

    final keyPair = await _readAdminKey();

    if (keyPair == null) {
      throw StateError('Admin-Schluessel fehlt.');
    }

    try {
      final publicKey = await keyPair.extractPublicKey();
      final encodedPublicKey = _encode(publicKey.bytes);

      if (trustedPublicKey.isEmpty || encodedPublicKey != trustedPublicKey) {
        throw StateError(
          'Der feste oeffentliche Pruefschluessel '
          'fehlt oder passt nicht. Starte den Build '
          'mit JSTUDIOS_PUBLIC_KEY.',
        );
      }

      if (centralAuthorityEnabled) {
        // Never consult or mutate the local registry in authority mode.
        // A transport failure must not result in a locally signed invitation.
        return _centralRecord(
          await _centralClient().issue(keyPair, normalizedEmail, validDays),
        );
      }
      final existing = await issuedLicenses(admin);

      final alreadyIssued = existing.any(
        (entry) => entry.email == normalizedEmail,
      );

      if (!alreadyIssued && existing.length >= maximumUsers) {
        throw StateError(
          'Das lokale Limit von $maximumUsers '
          'Benutzern wurde erreicht.',
        );
      }

      final now = DateTime.now().toUtc();
      final expiry = now.add(Duration(days: validDays));

      final random = Random.secure();
      final licenseId = List<int>.generate(16, (_) => random.nextInt(256));

      final payload = <String, dynamic>{
        'v': 1,
        'id': _encode(licenseId),
        'tenant': MicrosoftAuthService.tenantId,
        'email': normalizedEmail,
        'issued': now.millisecondsSinceEpoch,
        'expires': expiry.millisecondsSinceEpoch,
      };

      final payloadBytes = utf8.encode(jsonEncode(payload));

      final signature = await _algorithm.sign(payloadBytes, keyPair: keyPair);

      final license = '${_encode(payloadBytes)}.${_encode(signature.bytes)}';

      final record = IssuedAccess(
        email: normalizedEmail,
        issuedAt: now,
        expiresAt: expiry,
        license: license,
      );

      existing.removeWhere((entry) => entry.email == normalizedEmail);

      existing.add(record);

      final updated = existing
          .map((entry) => jsonEncode(entry.toJson()))
          .toList();
      await _prefs.setStringList(_registryName, updated);
      final readBack = await _prefs.getStringList(_registryName);
      if (!listEquals(updated, readBack)) {
        throw StateError('Die Einladungsliste konnte nicht bestaetigt werden.');
      }

      return record;
    } finally {
      keyPair.destroy();
    }
  }

  Future<bool> verifyLicense(String license, MicrosoftUser user) async {
    if (centralAuthorityEnabled) {
      if (!hasTrustedPublicKey) return false;
      return await CentralPilotLicense.verify(
            code: license,
            authorityPin: centralAuthorityPublicKey,
            additionalPins: _additionalAuthorityPins,
            tenant: user.tenantId,
            email: normalizeEmail(user.email),
            now: DateTime.now(),
          ) !=
          null;
    }
    if (trustedPublicKey.isEmpty) return false;

    try {
      final parts = license.trim().split('.');

      if (parts.length != 2) return false;

      final payloadBytes = _decode(parts[0]);
      final signatureBytes = _decode(parts[1]);
      final publicBytes = _decode(trustedPublicKey);

      if (publicBytes.length != 32 || signatureBytes.length != 64) {
        return false;
      }

      final payload =
          jsonDecode(utf8.decode(payloadBytes)) as Map<String, dynamic>;

      if (payload['v'] != 1 ||
          payload['tenant'] != user.tenantId ||
          payload['email'] != normalizeEmail(user.email)) {
        return false;
      }

      final issuedAt = payload['issued'];
      final expiresAt = payload['expires'];

      if (issuedAt is! int || expiresAt is! int) {
        return false;
      }

      final now = DateTime.now().toUtc().millisecondsSinceEpoch;

      if (issuedAt > now || expiresAt <= now || expiresAt <= issuedAt) {
        return false;
      }

      final publicKey = SimplePublicKey(publicBytes, type: KeyPairType.ed25519);

      // await ist hier wichtig, damit auch Fehler
      // der asynchronen Pruefung abgefangen werden.
      return await _algorithm.verify(
        payloadBytes,
        signature: Signature(signatureBytes, publicKey: publicKey),
      );
    } catch (_) {
      return false;
    }
  }

  String _grantStorageKey(MicrosoftUser user) =>
      'jstudios.access.grant.v3.${user.tenantId.toLowerCase()}.${user.id.toLowerCase()}';

  Future<CentralPilotAccountGrant?> _verifyAccountGrant(
    String code,
    MicrosoftUser user,
  ) async {
    if (!accountAdmissionEnabled || !hasTrustedPublicKey) return null;
    return CentralPilotAccountGrant.verify(
      code: code,
      authorityPin: centralAuthorityPublicKey,
      additionalPins: _additionalAuthorityPins,
      tenant: user.tenantId,
      objectId: user.id,
      now: _grantClock(),
    );
  }

  Future<CentralPilotAccountGrant?> _savedAccountGrant(
    MicrosoftUser user,
  ) async {
    final code = await _prefs.getString(_grantStorageKey(user));
    return code == null ? null : _verifyAccountGrant(code, user);
  }

  Future<bool> _validAccountGrant(String code, MicrosoftUser user) async =>
      await _verifyAccountGrant(code, user) != null;

  /// Renew an existing, verified grant ahead of expiry when entering the
  /// workspace. The initial account-binding protocol is unchanged.
  /// Only a still-valid, identical cached grant survives a transient outage.
  Future<bool> renewOrClaimAccount(
    MicrosoftUser user,
    Future<String> Function() acquireToken,
  ) async {
    if (!accountAdmissionEnabled) return false;
    final cached = await _savedAccountGrant(user);
    if (cached != null &&
        !PilotGrantRenewalPolicy.due(
          issued: cached.issued,
          expires: cached.expires,
          now: _grantClock(),
        )) {
      return true;
    }
    try {
      return await claimAccount(user, await acquireToken());
    } catch (error) {
      final transient =
          error is TimeoutException ||
          error is http.ClientException ||
          error is _TemporaryAdmissionUnavailable;
      if (transient && cached != null) {
        final current = await _savedAccountGrant(user);
        if (current?.code == cached.code) return true;
      }
      rethrow;
    }
  }

  Future<void> _discardAdmissionBody(http.StreamedResponse response) async {
    try {
      await response.stream.drain<void>().timeout(const Duration(seconds: 10));
    } catch (_) {
      // The HTTP status has already been received. A response-body failure
      // must not turn a definitive denial into a transient connection error.
    }
  }

  Future<bool> claimAccount(MicrosoftUser user, String token) async {
    if (!accountAdmissionEnabled ||
        !hasTrustedPublicKey ||
        token.isEmpty ||
        token.length > 16384) {
      throw StateError('Admission unavailable');
    }
    final base = Uri.parse(centralAuthorityEndpoint);
    if (base.scheme != 'https' ||
        base.path != '/v1/admin/execute' ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw StateError('Invalid authority endpoint');
    }
    final request = http.Request(
      'POST',
      base.replace(path: '/v1/admission/claim'),
    )..followRedirects = false;
    request.headers['Authorization'] = 'Bearer $token';
    final client = centralHttpClient ?? http.Client();
    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 45));
      if (response.statusCode == 403 || response.statusCode == 401) {
        final key = _grantStorageKey(user);
        try {
          await _prefs.remove(key);
          if (await _prefs.getString(key) != null) {
            throw StateError('Denied grant still stored');
          }
        } catch (_) {
          throw StateError('Denied grant could not be removed');
        } finally {
          await _discardAdmissionBody(response);
        }
        return false;
      }
      if (response.statusCode != 200) {
        await _discardAdmissionBody(response);
        if (const [429, 500, 502, 503, 504].contains(response.statusCode)) {
          throw _TemporaryAdmissionUnavailable();
        }
        throw StateError('Admission unavailable');
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 10),
      )) {
        if (bytes.length + chunk.length > 8192) {
          throw StateError('Admission response too large');
        }
        bytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(bytes));
      final grant = data is Map && data['result'] is Map
          ? data['result']['grant']
          : null;
      if (grant is! String || !await _validAccountGrant(grant, user)) {
        throw StateError('Invalid account grant');
      }
      final key = _grantStorageKey(user);
      await _prefs.setString(key, grant);
      if (await _prefs.getString(key) != grant) {
        throw StateError('Account grant not persisted');
      }
      return true;
    } finally {
      if (centralHttpClient == null) client.close();
    }
  }

  Future<bool> hasValidSavedLicense(MicrosoftUser user) async {
    if (accountAdmissionEnabled) {
      return await _savedAccountGrant(user) != null;
    }
    final value = await _prefs.getString(_licenseStorageKey(user));

    if (value == null) return false;

    return verifyLicense(value, user);
  }

  Future<bool> activate(MicrosoftUser user, String license) async {
    if (accountAdmissionEnabled) return false;
    final valid = await verifyLicense(license, user);

    if (!valid) return false;

    final key = _licenseStorageKey(user);
    final code = license.trim();
    await _prefs.setString(key, code);
    // Never report successful activation if the platform did not persist it.
    return await _prefs.getString(key) == code;
  }
}
