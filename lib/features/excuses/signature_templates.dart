import 'dart:typed_data';

import '../../core/app_version.dart';
import '../../core/microsoft_user.dart';
import 'signature_v3_store.dart';
import 'signature_vault.dart';
import 'signature_vault_codec.dart';

/// Both the settings editor and excuse generator select the same generation.
/// The inactive generation is never read, migrated or cleared automatically.
class SignatureTemplates {
  SignatureTemplates.forUser(MicrosoftUser user)
    : _legacy = JStudiosSignatureVault.forUser(user),
      _current = JStudiosSignatureV3Store.forUser(user);
  final JStudiosSignatureVault _legacy;
  final JStudiosSignatureV3Store _current;
  static const automatic = JStudiosAppVersion.signatureV3Enabled;

  Future<List<String>> labels() =>
      automatic ? _current.labels() : _legacy.labels();
  Future<Uint8List?> read(String label) =>
      automatic ? _current.readSignature(label) : _legacy.read(label);
  Future<SignatureVaultSnapshot> snapshot() =>
      automatic ? _current.snapshot() : _legacy.snapshot();
  Future<void> register(Uint8List bytes) async {
    if (automatic) {
      await _current.register(bytes);
    } else {
      await _legacy.register(bytes);
    }
  }

  Future<void> delete(String label) =>
      automatic ? _current.delete(label) : _legacy.delete(label);
  Future<int> importReviewed(
    SignatureTransferReview review, {
    bool Function()? active,
  }) {
    if (automatic) {
      throw UnsupportedError('Manual legacy transfer is not available in v3');
    }
    return _legacy.importReviewed(review, active: active);
  }
}
