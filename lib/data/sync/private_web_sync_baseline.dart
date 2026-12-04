import 'dart:convert';

import '../../core/microsoft_user.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import '../storage/sync_storage.dart';
import 'pending_write.dart';

/// Separate browser sync lineage, not the native SharedPreferences marker.
/// The actual confirmed cloud bytes and file identity survive reload.
/// This local record is not an external backup or an authorization credential.
class PrivateWebSyncBaseline {
  PrivateWebSyncBaseline._(
    this.itemId,
    this.etag,
    this.document,
    this.rawDocument,
  );
  final String itemId, etag;
  final JStudiosV080CloudDocument document;
  final String rawDocument;

  static PrivateWebSyncBaseline verify({
    required MicrosoftUser user,
    required String itemId,
    required String etag,
    required String rawDocument,
  }) {
    if (itemId.isEmpty || etag.isEmpty) {
      throw const FormatException('Missing cloud version.');
    }
    final parsed = JStudiosV080CloudDocument.parse(
      rawDocument,
      user.tenantId,
      user.id,
      JStudiosSchoolRepository.syncTables.toSet(),
    );
    return PrivateWebSyncBaseline._(itemId, etag, parsed, rawDocument);
  }

  String encode() => jsonEncode({
    'version': 1,
    'itemId': itemId,
    'etag': etag,
    'document': rawDocument,
    'digest': PendingWriteIntent.digest(rawDocument),
  });

  static PrivateWebSyncBaseline decode(String raw, MicrosoftUser user) {
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> ||
        data.length != 5 ||
        data['version'] != 1 ||
        data['itemId'] is! String ||
        data['etag'] is! String ||
        data['document'] is! String ||
        data['digest'] !=
            PendingWriteIntent.digest(data['document'] as String)) {
      throw const FormatException('Invalid sync baseline.');
    }
    return verify(
      user: user,
      itemId: data['itemId'] as String,
      etag: data['etag'] as String,
      rawDocument: data['document'] as String,
    );
  }
}

/// Explicit initial confirmation, never rebase an established lineage silently.
abstract interface class PrivateWebBaselineStorage
    implements SyncPendingWriteStorage {
  Future<String?> readBase(String scope);
  Future<void> prepareInitialBase(String scope, List<int> bytes);
}

class PrivateWebBaselineState {
  const PrivateWebBaselineState({required this.raw, required this.pending});
  final String? raw;
  final bool pending;
}
