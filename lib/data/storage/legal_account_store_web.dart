import 'dart:convert';
import 'dart:js_interop';

import '../../core/legal_acceptance.dart';
import '../../core/legal_release_bundle.dart';

@JS('skolaryLegalReceipts.read')
external JSPromise<JSString> _read(JSString scope, JSString fingerprint);
@JS('skolaryLegalReceipts.compareWrite')
external JSPromise<JSBoolean> _compareWrite(
  JSString scope,
  JSString fingerprint,
  JSString? expected,
  JSString replacement,
);

Future<LegalReceiptStore> openLegalAccountStore(String scope) async {
  if (!LegalReleaseBundle.enabled ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(scope) ||
      const bool.fromEnvironment('SKOLARY_REVISION_PREFLIGHT_ONLY')) {
    throw StateError('Browser legal receipt store unavailable.');
  }
  return _BrowserLegalReceiptStore(scope);
}

Future<void> closeLegalAccountStore(LegalReceiptStore store) async {
  (store as _BrowserLegalReceiptStore)._closed = true;
}

final class _BrowserLegalReceiptStore implements LegalReceiptStore {
  _BrowserLegalReceiptStore(this.scope);
  final String scope;
  bool _closed = false;
  void _requireScope(String expected, String fingerprint) {
    if (_closed ||
        scope != expected ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) {
      throw StateError('Browser legal receipt scope unavailable.');
    }
  }

  @override
  Future<String?> read(String scope, String bundleFingerprint) async {
    _requireScope(scope, bundleFingerprint);
    final raw = (await _read(scope.toJS, bundleFingerprint.toJS).toDart).toDart;
    _requireScope(scope, bundleFingerprint);
    if (raw.length > 30000) throw StateError('Invalid receipt response.');
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 1 ||
        !decoded.containsKey('raw')) {
      throw StateError('Invalid receipt response.');
    }
    final value = decoded['raw'];
    if (value == null) return null;
    if (value is! String || value.isEmpty || value.length > 4096) {
      throw StateError('Invalid receipt payload.');
    }
    return value;
  }

  @override
  Future<bool> writeIfUnchanged(
    String scope,
    String bundleFingerprint,
    String? expectedRaw,
    String raw,
  ) async {
    _requireScope(scope, bundleFingerprint);
    if (raw.isEmpty ||
        raw.length > 4096 ||
        (expectedRaw != null &&
            (expectedRaw.isEmpty || expectedRaw.length > 4096))) {
      throw ArgumentError('Invalid receipt payload.');
    }
    final result = (await _compareWrite(
      scope.toJS,
      bundleFingerprint.toJS,
      expectedRaw?.toJS,
      raw.toJS,
    ).toDart).toDart;
    _requireScope(scope, bundleFingerprint);
    return result;
  }
}
