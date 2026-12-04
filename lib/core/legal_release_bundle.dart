import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'legal_acceptance.dart';
import 'skolary_assets.dart';

/// Exact bundle bytes are pinned by the release build configuration. This
/// loader does not decide whether a legal text has been approved.
final class LegalReleaseBundle {
  static const enabled = bool.fromEnvironment('SKOLARY_LEGAL_GATE_REQUIRED');
  static const pinnedSha256 = String.fromEnvironment(
    'SKOLARY_LEGAL_BUNDLE_SHA256',
  );
  static const asset = 'assets/legal/release_bundle.json';

  static Future<LegalDocumentBundle> load() async {
    if (!enabled) throw StateError('Legal release gate not configured.');
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(pinnedSha256)) {
      throw StateError('Legal bundle integrity not confirmed.');
    }
    final data = await loadSkolaryAsset(asset);
    return parse(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      pinnedSha256,
    );
  }

  static LegalDocumentBundle parse(List<int> bytes, String expectedHash) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedHash) ||
        bytes.isEmpty ||
        bytes.length > 1024 * 1024 ||
        sha256.convert(bytes).toString() != expectedHash) {
      throw StateError('Legal bundle integrity not confirmed.');
    }
    final raw = jsonDecode(utf8.decode(bytes));
    if (raw is! Map<String, dynamic> ||
        raw.length != 3 ||
        raw['schema'] != 1 ||
        raw['schema'] is! int) {
      throw FormatException('Unknown legal bundle schema.');
    }
    LegalDocument document(String key, LegalDocumentKind kind) {
      final value = raw[key];
      if (value is! Map<String, dynamic> ||
          value.length != 4 ||
          value['version'] is! String ||
          value['language'] is! String ||
          value['text'] is! String ||
          value['sha256'] is! String) {
        throw FormatException('Invalid legal document.');
      }
      final doc = LegalDocument(
        kind: kind,
        version: value['version'] as String,
        language: value['language'] as String,
        text: value['text'] as String,
      );
      if (doc.digest != value['sha256']) {
        throw StateError('Legal document integrity not confirmed.');
      }
      return doc;
    }

    return LegalDocumentBundle(
      terms: document('terms', LegalDocumentKind.terms),
      privacy: document('privacy', LegalDocumentKind.privacy),
    );
  }
}
