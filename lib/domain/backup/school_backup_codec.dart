import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../sync/snapshot_protocol.dart';

/// Versioned, password-encrypted school-record backup. No identity, timestamps
/// or records are exposed outside the authenticated ciphertext.
class SchoolBackupCodec {
  static const maxFileBytes = 16 * 1024 * 1024;
  static const _maxPlainBytes = 11 * 1024 * 1024;
  static const _format = 'skolary-school-backup-v1';
  static const _iterations = 600000;
  static final _aad = utf8.encode(_format);
  final _cipher = AesGcm.with256bits();
  final _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _iterations,
    bits: 256,
  );

  void _checkPassword(String password) {
    if (password.runes.length < 12 || utf8.encode(password).length > 1024) {
      throw const FormatException(
        'Backup password must contain at least 12 characters.',
      );
    }
  }

  Future<SecretKey> _key(String password, List<int> salt) =>
      _kdf.deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  Future<Uint8List> encode({
    required JStudiosV080Snapshot snapshot,
    required String accountScope,
    required String password,
    required DateTime createdAt,
  }) async {
    _checkPassword(password);
    final plaintext = utf8.encode(
      JStudiosV080CloudDocument(
        tenantId: _format,
        userId: accountScope,
        snapshot: snapshot,
        writer: 'local-backup',
        writtenAt: createdAt,
      ).toJson(),
    );
    if (plaintext.length > _maxPlainBytes) {
      throw const FormatException('Backup exceeds the supported size.');
    }
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final key = await _key(password, salt);
    try {
      final box = await _cipher.encrypt(plaintext, secretKey: key, aad: _aad);
      final output = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': _format,
            'salt': base64Encode(salt),
            'nonce': base64Encode(box.nonce),
            'ciphertext': base64Encode(box.cipherText),
            'tag': base64Encode(box.mac.bytes),
          }),
        ),
      );
      if (output.length > maxFileBytes) {
        throw const FormatException('Backup exceeds the supported size.');
      }
      return output;
    } finally {
      key.destroy();
    }
  }

  Future<JStudiosV080CloudDocument> decode({
    required Uint8List bytes,
    required String accountScope,
    required String password,
    required Set<String> expectedTables,
  }) async {
    _checkPassword(password);
    if (bytes.isEmpty || bytes.length > maxFileBytes) {
      throw const FormatException('Invalid backup size.');
    }
    final raw = jsonDecode(utf8.decode(bytes));
    const fields = {'format', 'salt', 'nonce', 'ciphertext', 'tag'};
    if (raw is! Map<String, dynamic> ||
        raw.keys.toSet().length != fields.length ||
        !raw.keys.toSet().containsAll(fields) ||
        raw['format'] != _format) {
      throw const FormatException('Unknown backup format.');
    }
    List<int> field(String name, int min, int max) {
      final value = raw[name];
      if (value is! String || value.length > ((max + 2) ~/ 3) * 4) {
        throw const FormatException('Invalid encrypted backup field.');
      }
      final decoded = base64Decode(value);
      if (decoded.length < min || decoded.length > max) {
        throw const FormatException('Invalid encrypted backup field.');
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
      final plaintext = await _cipher.decrypt(box, secretKey: key, aad: _aad);
      return JStudiosV080CloudDocument.parse(
        utf8.decode(plaintext),
        _format,
        accountScope,
        expectedTables,
      );
    } on SecretBoxAuthenticationError {
      throw const FormatException('Wrong password or modified backup.');
    } finally {
      key.destroy();
    }
  }
}
