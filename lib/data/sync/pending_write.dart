import 'dart:convert';

import 'package:crypto/crypto.dart';

enum PendingWriteObservation { proposedPresent, unchanged, diverged }

/// Local-only write intent. Never stores authorization or signed URLs.
class PendingWriteIntent {
  PendingWriteIntent({
    required this.scope,
    required this.proposed,
    required this.previousId,
    required this.previousEtag,
    required this.previousDigest,
    this.mergeLocalFingerprint,
  }) {
    if (!_digestPattern.hasMatch(scope) ||
        proposed.isEmpty ||
        (mergeLocalFingerprint != null &&
            (previousId == null ||
                !_digestPattern.hasMatch(mergeLocalFingerprint!))) ||
        !((previousId == null &&
                previousEtag == null &&
                previousDigest == null) ||
            (previousId != null &&
                previousId!.isNotEmpty &&
                previousEtag != null &&
                previousEtag!.isNotEmpty &&
                previousDigest != null &&
                _digestPattern.hasMatch(previousDigest!)))) {
      throw const FormatException('Invalid pending write');
    }
  }

  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
  static String digest(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  final String scope;
  final String proposed;
  final String? previousId;
  final String? previousEtag;
  final String? previousDigest;
  final String? mergeLocalFingerprint;

  String toJson() => jsonEncode({
    'version': mergeLocalFingerprint == null ? 1 : 2,
    'scope': scope,
    'proposed': proposed,
    'proposedDigest': digest(proposed),
    'previousId': previousId,
    'previousEtag': previousEtag,
    'previousDigest': previousDigest,
    if (mergeLocalFingerprint != null)
      'mergeLocalFingerprint': mergeLocalFingerprint,
  });

  static PendingWriteIntent parse(String raw, String scope) {
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        !((value['version'] == 1 && value.length == 7) ||
            (value['version'] == 2 &&
                value.length == 8 &&
                value['mergeLocalFingerprint'] is String)) ||
        value['scope'] != scope ||
        value['proposed'] is! String ||
        value['proposedDigest'] != digest(value['proposed'] as String) ||
        !value.containsKey('previousId') ||
        !value.containsKey('previousEtag') ||
        !value.containsKey('previousDigest') ||
        (value['previousId'] != null && value['previousId'] is! String) ||
        (value['previousEtag'] != null && value['previousEtag'] is! String) ||
        (value['previousDigest'] != null &&
            value['previousDigest'] is! String)) {
      throw const FormatException('Invalid pending write');
    }
    return PendingWriteIntent(
      scope: scope,
      proposed: value['proposed'] as String,
      previousId: value['previousId'] as String?,
      previousEtag: value['previousEtag'] as String?,
      previousDigest: value['previousDigest'] as String?,
      mergeLocalFingerprint: value['version'] == 2
          ? value['mergeLocalFingerprint'] as String
          : null,
    );
  }

  PendingWriteObservation observe({
    required String? id,
    required String? etag,
    required String? content,
  }) {
    if (id == null && etag == null && content == null) {
      return previousId == null
          ? PendingWriteObservation.unchanged
          : PendingWriteObservation.diverged;
    }
    if (id == null ||
        id.isEmpty ||
        etag == null ||
        etag.isEmpty ||
        content == null) {
      return PendingWriteObservation.diverged;
    }
    if (content == proposed && (previousId == null || id == previousId)) {
      return PendingWriteObservation.proposedPresent;
    }
    if (id == previousId &&
        etag == previousEtag &&
        digest(content) == previousDigest) {
      return PendingWriteObservation.unchanged;
    }
    return PendingWriteObservation.diverged;
  }
}
