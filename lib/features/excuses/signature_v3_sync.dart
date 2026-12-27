import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../core/platform/browser_transaction_lock.dart';
import 'signature_vault_codec.dart';

/// Separate v3 payload. Uses the user's Microsoft AppFolder, without a
/// user-managed password or reads/writes of previous signature generations.
class SignatureV3Document {
  const SignatureV3Document(this.snapshot);
  final SignatureVaultSnapshot snapshot;
  static const filename = 'skolary-signatures-v3-current.json';
  static const format = 'skolary-signatures-v3';
  static const maxBytes = 6 * 1024 * 1024;

  String encode() {
    final raw = jsonEncode({
      'format': format,
      'account': snapshot.scope,
      'entries': snapshot.entries,
    });
    if (utf8.encode(raw).length > maxBytes) {
      throw const FormatException('Signature document too large');
    }
    return raw;
  }

  factory SignatureV3Document.decode(String raw, String account) {
    if (raw.length > maxBytes || utf8.encode(raw).length > maxBytes) {
      throw const FormatException('Signature document too large');
    }
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> ||
        data.length != 3 ||
        data['format'] != format ||
        data['account'] != account ||
        data['entries'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid signature document');
    }
    final entries = data['entries'] as Map<String, dynamic>;
    if (entries.length > SignatureVaultCodec.capacity) {
      throw const FormatException('Too many signatures');
    }
    final bytes = <String, Uint8List>{};
    for (final entry in entries.entries) {
      final value = entry.value;
      if (value is! String ||
          value.length >
              ((SignatureVaultSnapshot.maxEntryBytes + 2) ~/ 3) * 4) {
        throw const FormatException('Invalid signature entry');
      }
      final decoded = base64Decode(value);
      if (base64Encode(decoded) != value) {
        throw const FormatException('Noncanonical signature entry');
      }
      bytes[entry.key] = decoded;
    }
    return SignatureV3Document(
      SignatureVaultSnapshot.fromBytes(account, bytes),
    );
  }

  static Map<String, String> fingerprints(SignatureVaultSnapshot value) =>
      Map.unmodifiable({
        for (final e in value.entries.entries)
          e.key: sha256.convert(utf8.encode(e.value)).toString(),
      });
}

/// Retain only per-slot digests as the local common ancestor.
class SignatureV3Baseline {
  SignatureV3Baseline(Map<String, String> values)
    : entries = Map.unmodifiable(values) {
    if (entries.length > SignatureVaultCodec.capacity ||
        entries.entries.any(
          (e) =>
              e.key.trim().isEmpty ||
              e.key.length > 80 ||
              RegExp(r'[\x00-\x1f\x7f]').hasMatch(e.key) ||
              !RegExp(r'^[a-f0-9]{64}$').hasMatch(e.value),
        )) {
      throw const FormatException('Invalid signature baseline');
    }
  }
  factory SignatureV3Baseline.fromSnapshot(SignatureVaultSnapshot snapshot) =>
      SignatureV3Baseline(SignatureV3Document.fingerprints(snapshot));
  final Map<String, String> entries;
  bool matches(SignatureV3Baseline? other) =>
      other != null &&
      entries.length == other.entries.length &&
      entries.entries.every((e) => other.entries[e.key] == e.value);
}

class SignatureV3Merge {
  const SignatureV3Merge._(
    this.snapshot,
    this.conflicts,
    this.capacityConflict,
  );
  final SignatureVaultSnapshot? snapshot;
  final List<String> conflicts;
  final bool capacityConflict;
  bool get requiresReview => snapshot == null;

  factory SignatureV3Merge.compare({
    required SignatureVaultSnapshot local,
    required SignatureVaultSnapshot remote,
    required SignatureV3Baseline? baseline,
    bool? preferCloudForConflicts,
  }) {
    if (local.scope != remote.scope) {
      throw const FormatException('Wrong signature account');
    }
    final left = SignatureV3Document.fingerprints(local);
    final right = SignatureV3Document.fingerprints(remote);
    final base = baseline?.entries ?? const <String, String>{};
    final keys = {...left.keys, ...right.keys, ...base.keys}.toList()..sort();
    final selected = <String, Uint8List>{};
    final conflicts = <String>[];
    for (final label in keys) {
      final l = left[label], r = right[label], b = base[label];
      final competing = l != r && l != b && r != b;
      if (competing && preferCloudForConflicts == null) {
        conflicts.add(label);
        continue;
      }
      final winner = competing
          ? (preferCloudForConflicts! ? remote : local)
          : (l == r || r == b ? local : remote);
      if (winner.entries.containsKey(label)) {
        selected[label] = winner.bytes(label);
      }
    }
    final capacity =
        selected.length > SignatureVaultCodec.capacity ||
        selected.values.fold<int>(0, (n, v) => n + v.length) >
            SignatureVaultSnapshot.maxTotalBytes;
    if (conflicts.isNotEmpty || capacity) {
      return SignatureV3Merge._(null, List.unmodifiable(conflicts), capacity);
    }
    return SignatureV3Merge._(
      SignatureVaultSnapshot.fromBytes(local.scope, selected),
      const [],
      false,
    );
  }
}

/// Compare-and-swap is a required transport property. A preflight GET and an
/// unconditional PUT are not sufficient.
class SignatureV3Remote {
  SignatureV3Remote({required this.version, required this.raw}) {
    if (version.isEmpty ||
        version.length > 1024 ||
        raw.isEmpty ||
        raw.length > SignatureV3Document.maxBytes) {
      throw const FormatException('Invalid signature cloud state');
    }
  }
  final String version, raw;
  bool matches(SignatureV3Remote? other) =>
      other != null && version == other.version && raw == other.raw;
}

abstract interface class SignatureV3Transport {
  Future<SignatureV3Remote?> read();

  /// Atomically create only if absent or replace only the observed version.
  /// Return verified committed bytes, not a local optimistic result.
  Future<SignatureV3Remote> commit(SignatureV3Remote? expected, String raw);
  void close();
}

/// Durable write-ahead intent. No previous PNGs are kept in this record.
class SignatureV3Pending {
  SignatureV3Pending({
    required this.before,
    required this.target,
    required this.observedVersion,
    required this.observedFingerprint,
  }) {
    if ((observedVersion == null) != (observedFingerprint == null) ||
        (observedVersion != null &&
            (observedVersion!.isEmpty || observedVersion!.length > 1024)) ||
        (observedFingerprint != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(observedFingerprint!))) {
      throw const FormatException('Invalid signature publication');
    }
  }
  final SignatureV3Baseline before, target;
  final String? observedVersion, observedFingerprint;

  bool matches(SignatureV3Pending? other) =>
      other != null &&
      before.matches(other.before) &&
      target.matches(other.target) &&
      observedVersion == other.observedVersion &&
      observedFingerprint == other.observedFingerprint;

  Map<String, Object?> toJson() => {
    'before': before.entries,
    'target': target.entries,
    'observedVersion': observedVersion,
    'observedFingerprint': observedFingerprint,
  };

  factory SignatureV3Pending.fromJson(Map<String, dynamic> data) {
    if (data.length != 4 ||
        !data.containsKey('observedVersion') ||
        !data.containsKey('observedFingerprint')) {
      throw const FormatException('Invalid signature publication');
    }
    return SignatureV3Pending(
      before: SignatureV3Baseline(
        Map<String, String>.from(data['before'] as Map),
      ),
      target: SignatureV3Baseline(
        Map<String, String>.from(data['target'] as Map),
      ),
      observedVersion: data['observedVersion'] as String?,
      observedFingerprint: data['observedFingerprint'] as String?,
    );
  }
}

class SignatureV3Record {
  const SignatureV3Record(this.snapshot, this.baseline, {this.pending});
  final SignatureVaultSnapshot snapshot;
  final SignatureV3Baseline? baseline;
  final SignatureV3Pending? pending;
  bool matches(SignatureV3Record other) =>
      snapshot.scope == other.snapshot.scope &&
      snapshot.fingerprint == other.snapshot.fingerprint &&
      (baseline == null
          ? other.baseline == null
          : baseline!.matches(other.baseline)) &&
      (pending == null
          ? other.pending == null
          : pending!.matches(other.pending));
}

/// Store implementations serialize edits and atomically compare the entire
/// record before replacing the snapshot and baseline together.
abstract interface class SignatureV3Store {
  String get account;
  Future<SignatureV3Record> read();
  Future<void> validate(SignatureVaultSnapshot snapshot);
  Future<void> accept(
    SignatureV3Record expected,
    SignatureV3Record next, {
    required bool Function() active,
  });
}

class SignatureV3Review {
  const SignatureV3Review(
    this.local,
    this.remote,
    this.observed,
    this.merge, {
    this.uncertainPublication = false,
  });
  final bool uncertainPublication;
  final SignatureV3Record local;
  final SignatureVaultSnapshot remote;
  final SignatureV3Remote observed;
  final SignatureV3Merge merge;

  /// Preview the exact result. Normal conflicts keep unrelated changes.
  /// Uncertain publications and capacity conflicts require a full-set choice.
  bool get fullSetChoice => uncertainPublication || merge.capacityConflict;

  SignatureVaultSnapshot? resolution({required bool useCloud}) {
    if (fullSetChoice) return useCloud ? remote : local.snapshot;
    return SignatureV3Merge.compare(
      local: local.snapshot,
      remote: remote,
      baseline: local.pending?.before ?? local.baseline,
      preferCloudForConflicts: useCloud,
    ).snapshot;
  }
}

class SignatureV3Result {
  const SignatureV3Result({
    required this.localChanged,
    this.review,
    this.needsUpload = false,
  });
  final bool localChanged;
  final SignatureV3Review? review;

  /// A local edit survived an in-flight publication and still needs upload.
  final bool needsUpload;
}

class SignatureV3Sync {
  SignatureV3Sync({
    required this.store,
    required this.transport,
    required this.active,
  });
  final SignatureV3Store store;
  final SignatureV3Transport transport;
  final bool Function() active;
  bool _closed = false;
  static final _syncTails = <String, Future<void>>{};
  Future<T> _serial<T>(Future<T> Function() action) async {
    final before = _syncTails[store.account];
    final gate = Completer<void>();
    _syncTails[store.account] = gate.future;
    try {
      if (before != null) await before;
      _requireActive();
      // Different documents share the same pending publication journal.
      // Keep the entire cloud transaction exclusive, but allow independent
      // local edits through the separate secure-storage transaction lock.
      final accountDigest = sha256.convert(utf8.encode(store.account));
      return await withBrowserTransactionLock(
        'skolary-signature-v3-sync-$accountDigest',
        () async {
          _requireActive();
          return action();
        },
      );
    } finally {
      if (identical(_syncTails[store.account], gate.future)) {
        _syncTails.remove(store.account);
      }
      gate.complete();
    }
  }

  void _requireActive() {
    if (_closed || !active()) throw StateError('Signature session ended');
  }

  Future<SignatureV3Result> _apply(
    SignatureV3Record local,
    SignatureVaultSnapshot next,
    SignatureV3Remote? observed,
    SignatureVaultSnapshot? remote,
  ) async {
    _requireActive();
    if (next.scope != store.account) {
      throw const FormatException('Wrong signature account');
    }
    await store.validate(next);
    _requireActive();
    if (remote == null || next.fingerprint != remote.fingerprint) {
      final raw = SignatureV3Document(next).encode();
      final pending = SignatureV3Pending(
        before: SignatureV3Baseline.fromSnapshot(local.snapshot),
        target: SignatureV3Baseline.fromSnapshot(next),
        observedVersion: observed?.version,
        observedFingerprint: remote?.fingerprint,
      );
      await store.accept(
        local,
        SignatureV3Record(local.snapshot, local.baseline, pending: pending),
        active: () => !_closed && active(),
      );
      _requireActive();
      final committed = await transport.commit(observed, raw);
      _requireActive();
      if (committed.raw != raw) throw StateError('Unverified signature write');
      return _completePublication(pending, next, committed);
    }
    final baseline = SignatureV3Baseline.fromSnapshot(next);
    final changed = next.fingerprint != local.snapshot.fingerprint;
    if (changed || !baseline.matches(local.baseline) || local.pending != null) {
      await store.accept(
        local,
        SignatureV3Record(next, baseline),
        active: () => !_closed && active(),
      );
    }
    return SignatureV3Result(localChanged: changed);
  }

  Future<SignatureV3Result> _completePublication(
    SignatureV3Pending pending,
    SignatureVaultSnapshot remote,
    SignatureV3Remote observed,
  ) async {
    _requireActive();
    final current = await store.read();
    _requireActive();
    if (!pending.matches(current.pending)) {
      throw StateError('Signature publication changed');
    }
    final merge = SignatureV3Merge.compare(
      local: current.snapshot,
      remote: remote,
      baseline: pending.before,
    );
    if (merge.requiresReview) {
      return SignatureV3Result(
        localChanged: false,
        review: SignatureV3Review(current, remote, observed, merge),
      );
    }
    final next = merge.snapshot!;
    await store.validate(next);
    _requireActive();
    await store.accept(
      current,
      SignatureV3Record(next, SignatureV3Baseline.fromSnapshot(remote)),
      active: () => !_closed && active(),
    );
    return SignatureV3Result(
      localChanged: next.fingerprint != current.snapshot.fingerprint,
      needsUpload: next.fingerprint != remote.fingerprint,
    );
  }

  Future<SignatureV3Result> synchronize() => _serial(_synchronize);

  Future<SignatureV3Result> _synchronize() async {
    _requireActive();
    var local = await store.read();
    final observed = await transport.read();
    _requireActive();
    final pending = local.pending;
    if (pending != null) {
      final remote = observed == null
          ? null
          : SignatureV3Document.decode(observed.raw, store.account).snapshot;
      if (remote != null) {
        await store.validate(remote);
        _requireActive();
        if (pending.target.matches(SignatureV3Baseline.fromSnapshot(remote))) {
          // A lost response or restart after the remote commit is recoverable.
          return _completePublication(pending, remote, observed!);
        }
      }
      final unchanged =
          observed?.version == pending.observedVersion &&
          remote?.fingerprint == pending.observedFingerprint;
      if (!unchanged) {
        if (remote == null) {
          throw StateError('Pending signature publication uncertain');
        }
        if (remote.fingerprint == local.snapshot.fingerprint) {
          return _apply(local, local.snapshot, observed, remote);
        }
        // Cannot prove whether another device changed the file before or
        // after our unknown commit. Do not silently restore or delete slots.
        return SignatureV3Result(
          localChanged: false,
          review: SignatureV3Review(
            local,
            remote,
            observed!,
            const SignatureV3Merge._(null, [], false),
            uncertainPublication: true,
          ),
        );
      }
      final cleared = SignatureV3Record(local.snapshot, local.baseline);
      await store.accept(local, cleared, active: () => !_closed && active());
      local = cleared;
    }
    if (observed == null) {
      if (local.baseline != null) {
        throw StateError('Previously synchronized signature document missing');
      }
      if (local.snapshot.count == 0) {
        return const SignatureV3Result(localChanged: false);
      }
      return _apply(local, local.snapshot, null, null);
    }
    final remote = SignatureV3Document.decode(
      observed.raw,
      store.account,
    ).snapshot;
    await store.validate(remote);
    _requireActive();
    final merge = SignatureV3Merge.compare(
      local: local.snapshot,
      remote: remote,
      baseline: local.baseline,
    );
    if (merge.requiresReview) {
      return SignatureV3Result(
        localChanged: false,
        review: SignatureV3Review(local, remote, observed, merge),
      );
    }
    return _apply(local, merge.snapshot!, observed, remote);
  }

  Future<SignatureV3Result> resolve(
    SignatureV3Review review, {
    required bool useCloud,
  }) => _serial(() => _resolve(review, useCloud: useCloud));

  Future<SignatureV3Result> _resolve(
    SignatureV3Review review, {
    required bool useCloud,
  }) async {
    _requireActive();
    final current = await store.read();
    final observed = await transport.read();
    _requireActive();
    if (!current.matches(review.local) || !review.observed.matches(observed)) {
      throw StateError('Signature review is stale');
    }
    final remote = SignatureV3Document.decode(
      observed!.raw,
      store.account,
    ).snapshot;
    final selected = review.resolution(useCloud: useCloud);
    if (selected == null) {
      throw StateError('Signature merge exceeds capacity');
    }
    return _apply(current, selected, observed, remote);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    transport.close();
  }
}
