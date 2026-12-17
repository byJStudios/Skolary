import 'dart:convert';

import 'package:crypto/crypto.dart';

enum LegalDocumentKind { terms, privacy }

/// An immutable *displayed* text snapshot. No remote fetch or implied approval.
/// The future release manifest must supply the approved snapshots and versions.
final class LegalDocument {
  LegalDocument({
    required this.kind,
    required this.version,
    required this.language,
    required this.text,
  }) : digest = sha256.convert(utf8.encode(text)).toString() {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(version) ||
        !RegExp(r'^[a-z]{2}$').hasMatch(language) ||
        text.trim().isEmpty ||
        utf8.encode(text).length > 512 * 1024) {
      throw ArgumentError('Invalid legal document snapshot.');
    }
  }

  final LegalDocumentKind kind;
  final String version, language, text, digest;

  Map<String, String> get identity => {
    'kind': kind.name,
    'version': version,
    'language': language,
    'sha256': digest,
  };
}

final class LegalDocumentBundle {
  LegalDocumentBundle({required this.terms, required this.privacy}) {
    if (terms.kind != LegalDocumentKind.terms ||
        privacy.kind != LegalDocumentKind.privacy) {
      throw ArgumentError('Incorrect legal document roles.');
    }
  }

  final LegalDocument terms, privacy;
  String get fingerprint => sha256
      .convert(utf8.encode(jsonEncode([terms.identity, privacy.identity])))
      .toString();
}

/// UI intent, not a stored receipt or proof of legal capacity.
final class LegalAcceptanceIntent {
  const LegalAcceptanceIntent({
    required this.bundleFingerprint,
    required this.uiLanguage,
    required this.termsAccepted,
    required this.privacyAcknowledged,
    this.analyticsChoice,
  });

  final String bundleFingerprint, uiLanguage;
  final bool? analyticsChoice;
  final bool termsAccepted, privacyAcknowledged;
}

enum LegalAcceptanceState { accepted, required, unavailable }

/// Injectable local persistence; caller must use exactly the supplied scope.
/// No production wiring, storage migration or network dependency here.
abstract interface class LegalReceiptStore {
  Future<String?> read(String scope, String bundleFingerprint);

  /// Atomic compare-and-write. Never replace a concurrent receipt.
  Future<bool> writeIfUnchanged(
    String scope,
    String bundleFingerprint,
    String? expectedRaw,
    String raw,
  );
}

/// Local receipt is not a trusted external signature or timestamp.
/// Scope is a precomputed, opaque authenticated account identifier.
/// Caller supplies an irreversible session lease (false after revocation).
final class LegalAcceptanceController {
  LegalAcceptanceController({
    required this.scope,
    required this.bundle,
    required this.store,
    required this.sessionActive,
    required this.now,
  }) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope)) {
      throw ArgumentError('Invalid account scope.');
    }
  }

  final String scope;
  final LegalDocumentBundle bundle;
  final LegalReceiptStore store;
  final bool Function() sessionActive;
  final DateTime Function() now;

  bool _busy = false;
  bool _revoked = false;
  static const languages = {'de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'};

  bool get _active {
    if (_revoked) return false;
    try {
      if (!sessionActive()) _revoked = true;
    } catch (_) {
      _revoked = true;
    }
    return !_revoked;
  }

  Map<String, Object> _receipt(String language, DateTime time) => {
    'schema': 1,
    'scope': scope,
    'terms': bundle.terms.identity,
    'privacy': bundle.privacy.identity,
    'termsAccepted': true,
    'privacyAcknowledged': true,
    'action': 'explicitCheckboxes',
    'uiLanguage': language,
    'acceptedAtUtc': time.toUtc().toIso8601String(),
  };

  bool _matches(String? raw) {
    if (raw == null || raw.length > 4096) return false;
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic>) return false;
      final language = value['uiLanguage'];
      final stamp = value['acceptedAtUtc'];
      if (language is! String ||
          !languages.contains(language) ||
          stamp is! String ||
          !stamp.endsWith('Z')) {
        return false;
      }
      final timestamp = DateTime.tryParse(stamp);
      if (timestamp == null ||
          timestamp.isAfter(now().toUtc()) ||
          timestamp.toIso8601String() != stamp) {
        return false;
      }
      final expected = _receipt(language, timestamp);
      // Exact schema/identity/action match; no defaults or coerced booleans.
      if (value.length != expected.length) return false;
      for (final entry in expected.entries) {
        final actual = value[entry.key];
        if (entry.value is Map) {
          if (actual is! Map || actual.length != (entry.value as Map).length) {
            return false;
          }
          for (final field in (entry.value as Map).entries) {
            if (actual[field.key] != field.value) return false;
          }
        } else if (actual != entry.value ||
            actual.runtimeType != entry.value.runtimeType) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<LegalAcceptanceState> inspect() async {
    if (_busy || !_active) return LegalAcceptanceState.unavailable;
    _busy = true;
    try {
      final raw = await store.read(scope, bundle.fingerprint);
      if (!_active) return LegalAcceptanceState.unavailable;
      return _matches(raw)
          ? LegalAcceptanceState.accepted
          : LegalAcceptanceState.required;
    } catch (_) {
      return LegalAcceptanceState.unavailable;
    } finally {
      _busy = false;
    }
  }

  Future<LegalAcceptanceState> accept(LegalAcceptanceIntent intent) async {
    if (_busy || !_active) return LegalAcceptanceState.unavailable;
    if (!intent.termsAccepted ||
        !intent.privacyAcknowledged ||
        !languages.contains(intent.uiLanguage) ||
        intent.bundleFingerprint != bundle.fingerprint) {
      return LegalAcceptanceState.required;
    }
    _busy = true;
    try {
      final existing = await store.read(scope, bundle.fingerprint);
      if (!_active) return LegalAcceptanceState.unavailable;
      if (_matches(existing)) return LegalAcceptanceState.accepted;
      final raw = jsonEncode(_receipt(intent.uiLanguage, now()));
      final committed = await store.writeIfUnchanged(
        scope,
        bundle.fingerprint,
        existing,
        raw,
      );
      if (!committed) return LegalAcceptanceState.unavailable;
      if (!_active) return LegalAcceptanceState.unavailable;
      final saved = await store.read(scope, bundle.fingerprint);
      if (!_active || saved != raw || !_matches(saved)) {
        return LegalAcceptanceState.unavailable;
      }
      return LegalAcceptanceState.accepted;
    } catch (_) {
      return LegalAcceptanceState.unavailable;
    } finally {
      _busy = false;
    }
  }
}
