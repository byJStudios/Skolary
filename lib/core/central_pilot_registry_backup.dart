import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'central_pilot_authority.dart';

/// Separate encrypted registry format; no private key, school records or tokens.
/// Only a complete, verified service-signed snapshot can be encoded.
class CentralPilotRegistryBackupCodec {
  static const format = 'skolary-central-registry-backup-v1';
  static const maxFileBytes = 1024 * 1024;
  static const _maxPlain = 600 * 1024;
  static const iterations = 600000;
  static final _aad = utf8.encode(format);
  final _cipher = AesGcm.with256bits();
  final _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  );

  Future<SecretKey> _key(String password, List<int> salt) async {
    if (password.runes.length < 12 || utf8.encode(password).length > 1024) {
      throw const FormatException('Sicherungspasswort: mindestens 12 Zeichen.');
    }
    final input = SecretKey(utf8.encode(password));
    try {
      return await _kdf.deriveKey(secretKey: input, nonce: salt);
    } finally {
      input.destroy();
    }
  }

  Future<Uint8List> encode(
    CentralPilotRegistrySnapshot snapshot,
    String password,
  ) async {
    final raw = utf8.encode(jsonEncode(snapshot.toJson()));
    if (raw.length > _maxPlain) {
      throw const FormatException('Sicherung zu gross.');
    }
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final key = await _key(password, salt);
    try {
      final box = await _cipher.encrypt(raw, secretKey: key, aad: _aad);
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
        throw const FormatException('Sicherung zu gross.');
      }
      return output;
    } finally {
      key.destroy();
    }
  }

  Future<CentralPilotRegistrySnapshot> decode({
    required Uint8List bytes,
    required String password,
    required String authorityPin,
    List<String> additionalPins = const [],
    required String tenant,
    required DateTime now,
  }) async {
    try {
      if (bytes.isEmpty || bytes.length > maxFileBytes) {
        throw const FormatException();
      }
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map<String, dynamic> ||
          raw.length != 5 ||
          raw['format'] != format) {
        throw const FormatException();
      }
      List<int> field(String name, int min, int max) {
        final value = raw[name];
        if (value is! String || value.length > ((max + 2) ~/ 3) * 4) {
          throw const FormatException();
        }
        final decoded = base64Decode(value);
        if (decoded.length < min ||
            decoded.length > max ||
            base64Encode(decoded) != value) {
          throw const FormatException();
        }
        return decoded;
      }

      final salt = field('salt', 16, 16);
      final box = SecretBox(
        field('ciphertext', 1, _maxPlain),
        nonce: field('nonce', 12, 12),
        mac: Mac(field('tag', 16, 16)),
      );
      final key = await _key(password, salt);
      try {
        final plain = await _cipher.decrypt(box, secretKey: key, aad: _aad);
        final result = await CentralPilotRegistrySnapshot.verify(
          envelope: jsonDecode(utf8.decode(plain)),
          authorityPin: authorityPin,
          additionalPins: additionalPins,
          tenant: tenant,
          now: now,
        );
        if (result == null) throw const FormatException();
        return result;
      } finally {
        key.destroy();
      }
    } catch (_) {
      // Never include decrypted input or raw JSON in an error or log.
      throw const FormatException(
        'Sicherung, Passwort oder Signatur ungueltig.',
      );
    }
  }
}
