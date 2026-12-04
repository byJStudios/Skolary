import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Separate account-bound, immutable signature revision stream. No school
/// record IDs, plaintext signatures or tokens are exposed by this interface.
class SignatureCloudHead {
  SignatureCloudHead(this.revision, this.encrypted) {
    if (revision < 1 || revision > maxRevisions || encrypted.isEmpty) {
      throw const FormatException('Invalid signature revision');
    }
  }
  static const maxRevisions = 128;
  final int revision;
  final String encrypted;
  late final String digest = sha256.convert(utf8.encode(encrypted)).toString();
  bool matches(SignatureCloudHead? other) =>
      other != null && revision == other.revision && digest == other.digest;
}

class SignatureSyncMarker {
  SignatureSyncMarker(this.revision, this.fingerprint, this.digest) {
    if (revision < 1 ||
        revision > SignatureCloudHead.maxRevisions ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('Invalid signature baseline');
    }
  }
  final int revision;
  final String fingerprint, digest;
  Map<String, Object> toJson() => {
    'revision': revision,
    'fingerprint': fingerprint,
    'digest': digest,
  };
  factory SignatureSyncMarker.fromJson(Map<String, dynamic> v) {
    if (v.length != 3) {
      throw const FormatException('Invalid signature baseline');
    }
    return SignatureSyncMarker(
      v['revision'] as int,
      v['fingerprint'] as String,
      v['digest'] as String,
    );
  }
  bool matches(SignatureSyncMarker? other) =>
      other != null &&
      revision == other.revision &&
      fingerprint == other.fingerprint &&
      digest == other.digest;
}

abstract interface class SignatureCloudTransport {
  Future<SignatureCloudHead?> readHead({SignatureSyncMarker? previous});

  /// Compare exact observed predecessor, create the next immutable name, and
  /// verify committed bytes. Never replace an existing remote file.
  Future<SignatureCloudHead> publish(
    SignatureCloudHead? expected,
    String encrypted,
  );
  void close();
}
