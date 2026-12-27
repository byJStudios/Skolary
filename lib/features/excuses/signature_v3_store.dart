import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/microsoft_user.dart';
import '../../core/platform/browser_transaction_lock.dart';
import '../../core/updates/update_activity_gate.dart';
import '../../core/updates/update_pause_lease.dart';
import 'signature_v3_sync.dart';
import 'signature_vault_codec.dart';

/// Local v3 generation. A single platform secure-storage record holds the
/// current signatures, common-ancestor digests and any pending publication.
/// Never accesses v1 or v2 keys (including old unlock passwords).
class JStudiosSignatureV3Store implements SignatureV3Store {
  const JStudiosSignatureV3Store(this.account) : _storageScope = account;
  const JStudiosSignatureV3Store.fixture(this.account, this._storageScope);
  factory JStudiosSignatureV3Store.forUser(MicrosoftUser user) =>
      JStudiosSignatureV3Store('${user.tenantId}_${user.id}');

  @override
  final String account;
  final String _storageScope;
  static const _storage = FlutterSecureStorage();
  static final _tails = <String, Future<void>>{};
  static final _updateActivity = ScopedUpdateActivity();

  UpdatePauseLease? pauseForUpdate() => _updateActivity.tryPause(_key);
  static const _maxRecordBytes = SignatureV3Document.maxBytes + 32768;

  String get _key => 'jstudios.signature.v3.record.$_storageScope';

  void Function() watchExternalChanges(void Function() changed) =>
      watchBrowserStorageRecord(
        '${WebOptions.defaultOptions.publicKey}.$_key',
        changed,
      );

  Future<T> _serial<T>(Future<T> Function() action) =>
      _updateActivity.run(_key, () async {
        final key = _key;
        final previous = _tails[key];
        final gate = Completer<void>();
        _tails[key] = gate.future;
        try {
          if (previous != null) await previous;
          return await withBrowserTransactionLock(
            browserSecureStorageLock,
            action,
          );
        } finally {
          if (identical(_tails[key], gate.future)) _tails.remove(key);
          gate.complete();
        }
      });

  SignatureVaultSnapshot _snapshot(Map<String, String> values) =>
      SignatureVaultSnapshot.fromBytes(account, {
        for (final entry in values.entries)
          entry.key: base64Decode(entry.value),
      });

  Future<SignatureV3Record> _read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return SignatureV3Record(_snapshot({}), null);
    if (raw.length > _maxRecordBytes ||
        utf8.encode(raw).length > _maxRecordBytes) {
      throw const FormatException('Signature record too large');
    }
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> ||
        data.length != 4 ||
        data['version'] != 3 ||
        data['document'] is! String ||
        !data.containsKey('baseline') ||
        !data.containsKey('pending')) {
      throw const FormatException('Invalid signature record');
    }
    final snapshot = SignatureV3Document.decode(
      data['document'] as String,
      account,
    ).snapshot;
    return SignatureV3Record(
      snapshot,
      data['baseline'] == null
          ? null
          : SignatureV3Baseline(
              Map<String, String>.from(data['baseline'] as Map),
            ),
      pending: data['pending'] == null
          ? null
          : SignatureV3Pending.fromJson(
              Map<String, dynamic>.from(data['pending'] as Map),
            ),
    );
  }

  Future<void> _commit(
    SignatureV3Record expected,
    SignatureV3Record next, {
    required bool Function() active,
  }) async {
    if (expected.snapshot.scope != account ||
        next.snapshot.scope != account ||
        !active()) {
      throw StateError('Signature vault inactive or foreign');
    }
    final current = await _read();
    if (!current.matches(expected) || !active()) {
      throw StateError('Signature vault changed');
    }
    final changedImages = next.snapshot.entries.entries
        .where((e) => current.snapshot.entries[e.key] != e.value)
        .map((e) => e.value);
    await _validateImages(changedImages);
    final raw = jsonEncode({
      'version': 3,
      'document': SignatureV3Document(next.snapshot).encode(),
      'baseline': next.baseline?.entries,
      'pending': next.pending?.toJson(),
    });
    if (utf8.encode(raw).length > _maxRecordBytes) {
      throw const FormatException('Signature record too large');
    }
    if (!active()) throw StateError('Signature vault inactive');
    await _storage.write(key: _key, value: raw);
    if (await _storage.read(key: _key) != raw) {
      throw StateError('Signature commit unconfirmed');
    }
  }

  @override
  Future<SignatureV3Record> read() => _serial(_read);

  @override
  Future<void> accept(
    SignatureV3Record expected,
    SignatureV3Record next, {
    required bool Function() active,
  }) => _serial(() => _commit(expected, next, active: active));

  @override
  Future<void> validate(SignatureVaultSnapshot snapshot) async {
    if (snapshot.scope != account) {
      throw const FormatException('Wrong signature account');
    }
    await _validateImages(snapshot.entries.values);
  }

  Future<void> _validateImages(Iterable<String> values) async {
    for (final value in values) {
      final bytes = base64Decode(value);
      SignatureVaultSnapshot.validatePng(bytes);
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

  Future<SignatureVaultSnapshot> snapshot() =>
      _serial(() async => (await _read()).snapshot);
  Future<List<String>> labels() =>
      _serial(() async => (await _read()).snapshot.entries.keys.toList());
  Future<Uint8List?> readSignature(String label) => _serial(() async {
    final current = (await _read()).snapshot;
    return current.entries.containsKey(label) ? current.bytes(label) : null;
  });

  Future<void> _edit(
    SignatureV3Record current,
    Map<String, String> entries,
    bool Function() active,
  ) => _commit(
    current,
    SignatureV3Record(
      _snapshot(entries),
      current.baseline,
      pending: current.pending,
    ),
    active: active,
  );

  Future<void> save(String label, Uint8List bytes, {bool Function()? active}) =>
      _serial(() async {
        final current = await _read();
        await _edit(current, {
          ...current.snapshot.entries,
          label: base64Encode(bytes),
        }, active ?? () => true);
      });

  Future<String> register(Uint8List bytes, {bool Function()? active}) =>
      _serial(() async {
        final current = await _read();
        final entries = Map<String, String>.of(current.snapshot.entries);
        if (entries.length >= SignatureVaultCodec.capacity) {
          throw StateError(
            'Maximum ${SignatureVaultCodec.capacity} signatures',
          );
        }
        var index = 1;
        while (entries.containsKey('Unterschrift $index')) {
          index++;
        }
        final label = 'Unterschrift $index';
        entries[label] = base64Encode(bytes);
        await _edit(current, entries, active ?? () => true);
        return label;
      });

  /// Replace exactly the reviewed slot; never delete it first. A concurrent
  /// change or cancellation leaves the latest vault intact.
  Future<void> replace(
    String label,
    Uint8List bytes, {
    required String expectedDigest,
    bool Function()? active,
  }) => _serial(() async {
    final current = await _read();
    if (!current.snapshot.entries.containsKey(label) ||
        SignatureV3Document.fingerprints(current.snapshot)[label] !=
            expectedDigest) {
      throw StateError('Signature changed; review again');
    }
    await _edit(current, {
      ...current.snapshot.entries,
      label: base64Encode(bytes),
    }, active ?? () => true);
  });

  Future<void> delete(
    String label, {
    bool Function()? active,
    String? expectedDigest,
  }) => _serial(() async {
    final current = await _read();
    if (expectedDigest != null &&
        current.snapshot.entries.containsKey(label) &&
        SignatureV3Document.fingerprints(current.snapshot)[label] !=
            expectedDigest) {
      throw StateError('Signature changed; review again');
    }
    final entries = Map<String, String>.of(current.snapshot.entries)
      ..remove(label);
    if (entries.length == current.snapshot.count) return;
    await _edit(current, entries, active ?? () => true);
  });
}
