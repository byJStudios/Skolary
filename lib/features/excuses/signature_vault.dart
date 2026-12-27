import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' as binary;
import 'dart:ui' as ui;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/microsoft_user.dart';
import '../../core/platform/browser_transaction_lock.dart';
import '../../domain/signature_cloud_protocol.dart';
import 'signature_vault_codec.dart';
import '../../core/updates/update_activity_gate.dart';
import '../../core/updates/update_pause_lease.dart';

class SignatureLocalRecord {
  const SignatureLocalRecord(this.snapshot, this.marker);
  final SignatureVaultSnapshot snapshot;
  final SignatureSyncMarker? marker;
  bool matches(SignatureLocalRecord other) =>
      snapshot.fingerprint == other.snapshot.fingerprint &&
      (marker == null ? other.marker == null : marker!.matches(other.marker));
}

/// One generation-2 record per identity; a committed record contains BOTH
/// the local vault and its cloud baseline. Old v1 keys are not read or erased.
class JStudiosSignatureVault {
  const JStudiosSignatureVault(this.scope) : _storageScope = scope;
  const JStudiosSignatureVault.fixture(this.scope, this._storageScope);
  factory JStudiosSignatureVault.forUser(MicrosoftUser user) =>
      JStudiosSignatureVault('${user.tenantId}_${user.id}');
  final String scope;
  final String _storageScope;
  static const storage = FlutterSecureStorage();
  static final _tails = <String, Future<void>>{};
  static final _updateActivity = ScopedUpdateActivity();

  UpdatePauseLease? pauseForUpdate() => _updateActivity.tryPause(_storageScope);
  String get _recordKey => 'jstudios.signature.v2.record.$_storageScope';
  String get _unlockKey => 'jstudios.signature.v2.unlock.$_storageScope';

  Future<T> _serial<T>(Future<T> Function() action) =>
      _updateActivity.run(_storageScope, () async {
        final previous = _tails[scope];
        final gate = Completer<void>();
        _tails[scope] = gate.future;
        try {
          if (previous != null) await previous;
          return await withBrowserTransactionLock(
            browserSecureStorageLock,
            action,
          );
        } finally {
          if (identical(_tails[scope], gate.future)) _tails.remove(scope);
          gate.complete();
        }
      });

  SignatureVaultSnapshot _snapshot(Map<String, String> entries) =>
      SignatureVaultSnapshot.fromBytes(scope, {
        for (final e in entries.entries) e.key: base64Decode(e.value),
      });

  Future<SignatureLocalRecord> _record() async {
    final raw = await storage.read(key: _recordKey);
    if (raw == null) return SignatureLocalRecord(_snapshot({}), null);
    if (raw.length > 6 * 1024 * 1024) {
      throw const FormatException('Signature record too large');
    }
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic> ||
        json.length != 3 ||
        json['version'] != 2 ||
        json['entries'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid signature record');
    }
    final entries = Map<String, String>.from(json['entries'] as Map);
    final marker = json['marker'];
    return SignatureLocalRecord(
      _snapshot(entries),
      marker == null
          ? null
          : SignatureSyncMarker.fromJson(marker as Map<String, dynamic>),
    );
  }

  Future<void> _commit(
    SignatureLocalRecord expected,
    SignatureLocalRecord next, {
    bool Function()? active,
  }) async {
    if (next.snapshot.scope != scope || active?.call() == false) {
      throw StateError('Signature vault inactive');
    }
    final current = await _record();
    if (!current.matches(expected) || active?.call() == false) {
      throw StateError('Signature vault changed');
    }
    final data = jsonEncode({
      'version': 2,
      'entries': next.snapshot.entries,
      'marker': next.marker?.toJson(),
    });
    // A single secure-storage write commits both data and baseline. No
    // external file replacement or automatic deletion of legacy data.
    if (active?.call() == false) throw StateError('Signature import cancelled');
    await storage.write(key: _recordKey, value: data);
    if (await storage.read(key: _recordKey) != data) {
      throw StateError('Signature commit unconfirmed');
    }
  }

  Future<SignatureLocalRecord> record() => _serial(_record);
  Future<SignatureVaultSnapshot> snapshot() =>
      _serial(() async => (await _record()).snapshot);
  Future<List<String>> labels() =>
      _serial(() async => (await _record()).snapshot.entries.keys.toList());
  Future<binary.Uint8List?> read(String label) => _serial(() async {
    final s = (await _record()).snapshot;
    return s.entries.containsKey(label) ? s.bytes(label) : null;
  });

  Future<void> save(String label, binary.Uint8List bytes) => _serial(() async {
    final current = await _record();
    final next = _snapshot({
      ...current.snapshot.entries,
      label: base64Encode(bytes),
    });
    await _commit(current, SignatureLocalRecord(next, current.marker));
  });

  Future<void> register(binary.Uint8List bytes) => _serial(() async {
    final current = await _record();
    final entries = Map<String, String>.of(current.snapshot.entries);
    if (entries.length >= SignatureVaultCodec.capacity) {
      throw StateError('Maximum ${SignatureVaultCodec.capacity} signatures');
    }
    var index = 1;
    while (entries.containsKey('Unterschrift $index')) {
      index++;
    }
    entries['Unterschrift $index'] = base64Encode(bytes);
    await _commit(
      current,
      SignatureLocalRecord(_snapshot(entries), current.marker),
    );
  });

  Future<void> delete(String label) => _serial(() async {
    final current = await _record();
    final entries = Map<String, String>.of(current.snapshot.entries)
      ..remove(label);
    await _commit(
      current,
      SignatureLocalRecord(_snapshot(entries), current.marker),
    );
  });

  Future<void> _validateImages(Iterable<String> values) async {
    for (final value in values) {
      final bytes = base64Decode(value);
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        try {
          if (!SignatureVaultSnapshot.supportedDimensions(
                frame.image.width,
                frame.image.height,
              ) ||
              codec.frameCount != 1) {
            throw const FormatException('Invalid signature image');
          }
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
  }

  Future<int> importReviewed(
    SignatureTransferReview review, {
    bool Function()? active,
  }) => _serial(() async {
    if (review.local.scope != scope || active?.call() == false) {
      throw StateError('Wrong or inactive signature vault');
    }
    final current = await _record();
    if (current.snapshot.fingerprint != review.local.fingerprint) {
      throw StateError('Signature vault changed; review again');
    }
    final checked = SignatureTransferReview.compare(
      current.snapshot,
      review.remote,
    );
    await _validateImages(checked.additions.values);
    if (active?.call() == false) throw StateError('Signature import cancelled');
    if (checked.additions.isEmpty) return 0;
    final next = _snapshot({...current.snapshot.entries, ...checked.additions});
    await _commit(
      current,
      SignatureLocalRecord(next, current.marker),
      active: active,
    );
    return checked.additions.length;
  });

  /// Pull only from a reviewed unchanged local state; validate every new PNG.
  Future<void> acceptCloud(
    SignatureLocalRecord expected,
    SignatureVaultSnapshot remote,
    SignatureSyncMarker marker, {
    required bool Function() active,
  }) => _serial(() async {
    if (marker.fingerprint != remote.fingerprint ||
        remote.scope != scope ||
        !active()) {
      throw StateError('Unverified signature cloud snapshot');
    }
    await _validateImages(
      remote.entries.entries
          .where((e) => expected.snapshot.entries[e.key] != e.value)
          .map((e) => e.value),
    );
    await _commit(
      expected,
      SignatureLocalRecord(remote, marker),
      active: active,
    );
  });

  /// Record a successful publication without overwriting local edits made
  /// while the network request was in flight.
  Future<void> markPublished(
    SignatureLocalRecord expected,
    SignatureSyncMarker marker, {
    required bool Function() active,
  }) => _serial(() async {
    if (expected.snapshot.fingerprint != marker.fingerprint || !active()) {
      throw StateError('Unverified publication');
    }
    final current = await _record();
    if (expected.marker == null
        ? current.marker != null
        : !expected.marker!.matches(current.marker)) {
      throw StateError('Signature baseline changed');
    }
    await _commit(
      current,
      SignatureLocalRecord(current.snapshot, marker),
      active: active,
    );
  });

  Future<String?> rememberedPassword() =>
      _serial(() => storage.read(key: _unlockKey));
  Future<void> rememberPassword(String password) =>
      _serial(() => storage.write(key: _unlockKey, value: password));
  Future<void> forgetPassword() =>
      _serial(() => storage.delete(key: _unlockKey));
}
