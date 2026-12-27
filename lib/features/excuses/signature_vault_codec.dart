import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as digest;
import 'package:cryptography/cryptography.dart';

/// Separate from ordinary school backups, sharing and sync. No identifying
/// data is present outside the authenticated ciphertext.
class SignatureVaultSnapshot {
  SignatureVaultSnapshot._(this.scope, this.entries);
  final String scope;
  final Map<String, String> entries;
  static const maxEntryBytes = 768 * 1024;
  static const maxTotalBytes = 4 * 1024 * 1024;

  factory SignatureVaultSnapshot.fromBytes(
    String scope,
    Map<String, Uint8List> values,
  ) {
    if (scope.isEmpty ||
        scope.length > 256 ||
        values.length > SignatureVaultCodec.capacity) {
      throw const FormatException('Invalid signature vault');
    }
    var total = 0;
    final result = <String, String>{};
    for (final label in values.keys.toList()..sort()) {
      final bytes = values[label]!;
      if (label.trim().isEmpty ||
          label.length > 80 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(label)) {
        throw const FormatException('Invalid signature label');
      }
      validatePng(bytes);
      total += bytes.length;
      if (total > maxTotalBytes) {
        throw const FormatException('Signature vault too large');
      }
      result[label] = base64Encode(bytes);
    }
    return SignatureVaultSnapshot._(scope, Map.unmodifiable(result));
  }

  /// Only the two supported exact raster formats; do not broaden decoder
  /// memory bounds. Existing 680x200 signatures are never rewritten.
  static bool supportedDimensions(int width, int height) =>
      (width == 680 && height == 200) || (width == 2040 && height == 600);

  /// Bound dimensions before passing imported bytes to a raster decoder.
  /// The receiver separately verifies actual decode before any storage write.
  static void validatePng(Uint8List bytes) {
    const magic = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 45 ||
        bytes.length > maxEntryBytes ||
        List.generate(
          8,
          (i) => bytes[i],
        ).asMap().entries.any((e) => e.value != magic[e.key])) {
      throw const FormatException('Invalid signature PNG');
    }
    final view = ByteData.sublistView(bytes);
    if (view.getUint32(8) != 13 ||
        ascii.decode(bytes.sublist(12, 16), allowInvalid: true) != 'IHDR' ||
        !supportedDimensions(view.getUint32(16), view.getUint32(20))) {
      throw const FormatException('Invalid signature dimensions');
    }
  }

  Uint8List bytes(String label) => base64Decode(entries[label]!);
  String get fingerprint =>
      digest.sha256.convert(utf8.encode(jsonEncode(entries))).toString();
  int get count => entries.length;
}

/// Additive first-device transfer: identical images deduplicate; colliding
/// labels are allocated a new free slot. Never replaces or deletes local
/// images. This is intentionally not a last-writer-wins sync implementation.
class SignatureTransferReview {
  SignatureTransferReview._(
    this.local,
    this.remote,
    this.additions,
    this.duplicates,
  );
  final SignatureVaultSnapshot local, remote;
  final Map<String, String> additions;
  final int duplicates;

  factory SignatureTransferReview.compare(
    SignatureVaultSnapshot local,
    SignatureVaultSnapshot remote,
  ) {
    if (local.scope != remote.scope) {
      throw const FormatException('Wrong signature vault account');
    }
    final used = local.entries.keys.toSet();
    final known = local.entries.values.toSet();
    final added = <String, String>{};
    var duplicates = 0;
    for (final entry in remote.entries.entries) {
      if (!known.add(entry.value)) {
        duplicates++;
        continue;
      }
      var label = entry.key;
      if (used.contains(label)) {
        var index = 1;
        while (used.contains('Unterschrift $index')) {
          index++;
        }
        label = 'Unterschrift $index';
      }
      used.add(label);
      added[label] = entry.value;
    }
    if (used.length > SignatureVaultCodec.capacity) {
      throw const FormatException(
        'Signature vault exceeds ${SignatureVaultCodec.capacity} slots',
      );
    }
    return SignatureTransferReview._(
      local,
      remote,
      Map.unmodifiable(added),
      duplicates,
    );
  }
}

class SignatureVaultCodec {
  static const capacity = 15;
  static const format = 'skolary-signature-vault-v1';
  static const maxFileBytes = 8 * 1024 * 1024;
  static const _maxPlainBytes = 6 * 1024 * 1024;
  static final _aad = utf8.encode(format);
  final _cipher = AesGcm.with256bits();
  final _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  );

  Future<SecretKey> _key(String password, List<int> salt) {
    if (password.runes.length < 12 || utf8.encode(password).length > 1024) {
      throw const FormatException(
        'Signature vault password must have at least 12 characters',
      );
    }
    return _kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
  }

  Future<Uint8List> encode(
    SignatureVaultSnapshot snapshot,
    String password,
  ) async {
    final plain = utf8.encode(
      jsonEncode({'scope': snapshot.scope, 'entries': snapshot.entries}),
    );
    if (plain.length > _maxPlainBytes) {
      throw const FormatException('Signature vault too large');
    }
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final key = await _key(password, salt);
    try {
      final box = await _cipher.encrypt(plain, secretKey: key, aad: _aad);
      final output = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': format,
            'salt': base64Encode(salt),
            'nonce': base64Encode(box.nonce),
            'ciphertext': base64Encode(box.cipherText),
            'tag': base64Encode(box.mac.bytes),
          }),
        ),
      );
      if (output.length > maxFileBytes) {
        throw const FormatException('Signature vault too large');
      }
      return output;
    } finally {
      key.destroy();
    }
  }

  Future<SignatureVaultSnapshot> decode(
    Uint8List bytes,
    String expectedScope,
    String password,
  ) async {
    if (bytes.isEmpty || bytes.length > maxFileBytes) {
      throw const FormatException('Invalid signature vault size');
    }
    final raw = jsonDecode(utf8.decode(bytes));
    const fields = {'format', 'salt', 'nonce', 'ciphertext', 'tag'};
    if (raw is! Map<String, dynamic> ||
        raw.length != fields.length ||
        !raw.keys.toSet().containsAll(fields) ||
        raw['format'] != format) {
      throw const FormatException('Unknown signature vault format');
    }
    List<int> field(String name, int min, int max) {
      final v = raw[name];
      if (v is! String || v.length > ((max + 2) ~/ 3) * 4) {
        throw const FormatException('Invalid vault field');
      }
      final decoded = base64Decode(v);
      if (decoded.length < min || decoded.length > max) {
        throw const FormatException('Invalid vault field');
      }
      return decoded;
    }

    final salt = field('salt', 16, 16);
    final box = SecretBox(
      field('ciphertext', 1, _maxPlainBytes),
      nonce: field('nonce', 12, 12),
      mac: Mac(field('tag', 16, 16)),
    );
    final key = await _key(password, salt);
    try {
      final plain = await _cipher.decrypt(box, secretKey: key, aad: _aad);
      final content = jsonDecode(utf8.decode(plain));
      if (content is! Map<String, dynamic> ||
          content.length != 2 ||
          content['scope'] != expectedScope ||
          content['entries'] is! Map<String, dynamic>) {
        throw const FormatException('Wrong signature vault account or format');
      }
      final entries = content['entries'] as Map<String, dynamic>;
      if (entries.length > SignatureVaultCodec.capacity) {
        throw const FormatException('Too many signatures');
      }
      return SignatureVaultSnapshot.fromBytes(expectedScope, {
        for (final e in entries.entries) e.key: base64Decode(e.value as String),
      });
    } on SecretBoxAuthenticationError {
      throw const FormatException('Wrong password or modified signature vault');
    } finally {
      key.destroy();
    }
  }
}
