import 'dart:convert';
import 'dart:typed_data';

import '../../domain/signature_cloud_protocol.dart';
import 'signature_vault.dart';
import 'signature_vault_codec.dart';

enum SignatureSyncStatus { locked, syncing, ready, conflict, failed }

class SignatureSyncConflict {
  const SignatureSyncConflict(this.local, this.remote, this.head);
  final SignatureLocalRecord local;
  final SignatureVaultSnapshot remote;
  final SignatureCloudHead head;
}

class SignatureSyncResult {
  const SignatureSyncResult({
    required this.revision,
    required this.localChanged,
    this.conflict,
  });
  final int revision;
  final bool localChanged;
  final SignatureSyncConflict? conflict;
}

/// Revision number and account are authenticated inside the encrypted
/// envelope. File-transfer envelopes cannot be used as cloud revisions.
class SignatureCloudCodec {
  final _codec = SignatureVaultCodec();
  String _scope(String scope, int revision) =>
      '$scope|signature-cloud-v2|$revision';
  SignatureVaultSnapshot _bind(SignatureVaultSnapshot snapshot, String scope) =>
      SignatureVaultSnapshot.fromBytes(scope, {
        for (final key in snapshot.entries.keys) key: snapshot.bytes(key),
      });
  Future<String> encode(
    SignatureVaultSnapshot snapshot,
    String password,
    int revision,
  ) async => utf8.decode(
    await _codec.encode(
      _bind(snapshot, _scope(snapshot.scope, revision)),
      password,
    ),
  );
  Future<SignatureVaultSnapshot> decode(
    SignatureCloudHead head,
    String scope,
    String password,
  ) async => _bind(
    await _codec.decode(
      Uint8List.fromList(utf8.encode(head.encrypted)),
      _scope(scope, head.revision),
      password,
    ),
    scope,
  );
}

/// No last-writer-wins: publish only to the next immutable revision.
/// Existing local data is replaced only when unmodified or explicitly
/// reviewed. Remote deletion affects the active vault, not old revisions.
class SignatureCloudSync {
  SignatureCloudSync({
    required this.vault,
    required this.transport,
    required this.active,
  });
  final JStudiosSignatureVault vault;
  final SignatureCloudTransport transport;
  final bool Function() active;
  final _codec = SignatureCloudCodec();
  SignatureCloudHead? _cachedHead;
  SignatureVaultSnapshot? _cachedRemote;
  String? _verifiedPassword;

  void _requireActive() {
    if (!active()) throw StateError('Signature session ended');
  }

  Future<SignatureVaultSnapshot> _decode(
    SignatureCloudHead head,
    String password,
  ) async {
    if (_cachedHead?.matches(head) == true &&
        _verifiedPassword == password &&
        _cachedRemote != null) {
      return _cachedRemote!;
    }
    final result = await _codec.decode(head, vault.scope, password);
    _requireActive();
    _cachedHead = head;
    _cachedRemote = result;
    _verifiedPassword = password;
    return result;
  }

  SignatureSyncMarker _marker(
    SignatureCloudHead head,
    SignatureVaultSnapshot snapshot,
  ) => SignatureSyncMarker(head.revision, snapshot.fingerprint, head.digest);

  Future<SignatureSyncResult> _publish(
    SignatureLocalRecord local,
    SignatureCloudHead? head,
    String password,
  ) async {
    _requireActive();
    final revision = (head?.revision ?? 0) + 1;
    if (revision > SignatureCloudHead.maxRevisions) {
      throw StateError('Signature history limit reached');
    }
    final raw = await _codec.encode(local.snapshot, password, revision);
    _requireActive();
    final committed = await transport.publish(head, raw);
    if (committed.revision != revision || committed.encrypted != raw) {
      throw StateError('Signature cloud commit unverified');
    }
    _requireActive();
    await vault.markPublished(
      local,
      _marker(committed, local.snapshot),
      active: active,
    );
    _cachedHead = committed;
    _cachedRemote = local.snapshot;
    _verifiedPassword = password;
    return SignatureSyncResult(revision: revision, localChanged: false);
  }

  Future<SignatureSyncResult> _accept(
    SignatureLocalRecord local,
    SignatureCloudHead head,
    SignatureVaultSnapshot remote,
  ) async {
    _requireActive();
    final changed = local.snapshot.fingerprint != remote.fingerprint;
    final marker = _marker(head, remote);
    if (changed || local.marker?.matches(marker) != true) {
      await vault.acceptCloud(local, remote, marker, active: active);
    }
    return SignatureSyncResult(revision: head.revision, localChanged: changed);
  }

  Future<SignatureSyncResult> synchronize(
    String password, {
    required bool allowCreate,
  }) async {
    _requireActive();
    final local = await vault.record();
    final marker = local.marker;
    final head = await transport.readHead(previous: marker);
    _requireActive();
    if (head == null) {
      if (marker != null || !allowCreate) {
        throw StateError('Signature cloud is missing');
      }
      return _publish(local, null, password);
    }
    if (marker != null &&
        (head.revision < marker.revision ||
            (head.revision == marker.revision &&
                head.digest != marker.digest))) {
      throw StateError('Signature cloud rolled back');
    }
    final remote = await _decode(head, password);
    if (local.snapshot.fingerprint == remote.fingerprint) {
      return _accept(local, head, remote);
    }
    if (marker == null) {
      if (local.snapshot.count == 0) return _accept(local, head, remote);
      return SignatureSyncResult(
        revision: head.revision,
        localChanged: false,
        conflict: SignatureSyncConflict(local, remote, head),
      );
    }
    final localChanged = local.snapshot.fingerprint != marker.fingerprint;
    final remoteChanged = remote.fingerprint != marker.fingerprint;
    if (!localChanged) return _accept(local, head, remote);
    if (!remoteChanged) return _publish(local, head, password);
    return SignatureSyncResult(
      revision: head.revision,
      localChanged: false,
      conflict: SignatureSyncConflict(local, remote, head),
    );
  }

  Future<SignatureSyncResult> resolve(
    SignatureSyncConflict conflict,
    String password, {
    required bool useCloud,
  }) async {
    _requireActive();
    final local = await vault.record();
    if (!local.matches(conflict.local)) {
      throw StateError('Local signature review is stale');
    }
    final head = await transport.readHead(previous: local.marker);
    if (head == null || !conflict.head.matches(head)) {
      throw StateError('Cloud signature review is stale');
    }
    final remote = await _decode(head, password);
    if (remote.fingerprint != conflict.remote.fingerprint) {
      throw StateError('Cloud signature review is stale');
    }
    return useCloud
        ? _accept(local, head, remote)
        : _publish(local, head, password);
  }

  void close() {
    _cachedHead = null;
    _cachedRemote = null;
    _verifiedPassword = null;
    transport.close();
  }
}
