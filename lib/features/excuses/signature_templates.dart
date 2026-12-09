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

  /// Reader-first rollout. Old b63 clients reject HD PNG dimensions.
  /// Keep HD writes off until all clients sharing the account can read them.
  static const highResolutionWrites = bool.fromEnvironment(
    'SKOLARY_SIGNATURE_HD_WRITE',
  );
  static const rasterScale = highResolutionWrites ? 3 : 1;

  /// Presentation order only; preserve canonical sync fingerprints.
  static int compareLabels(String a, String b) {
    final slot = RegExp(r'^Unterschrift ([1-9][0-9]*)$');
    final left = int.tryParse(slot.firstMatch(a)?.group(1) ?? '');
    final right = int.tryParse(slot.firstMatch(b)?.group(1) ?? '');
    if (left != null && right != null) {
      final order = left.compareTo(right);
      if (order != 0) return order;
    }
    if (left != null && right == null) return -1;
    if (left == null && right != null) return 1;
    return a.compareTo(b);
  }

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

  Future<void> replace(
    String label,
    Uint8List bytes, {
    required String expectedDigest,
    bool Function()? active,
  }) {
    if (!automatic) throw UnsupportedError('Slot replacement requires V3');
    return _current.replace(
      label,
      bytes,
      expectedDigest: expectedDigest,
      active: active,
    );
  }

  Future<void> delete(String label, {String? expectedDigest}) => automatic
      ? _current.delete(label, expectedDigest: expectedDigest)
      : _legacy.delete(label);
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
