import 'dart:convert';

import 'snapshot_protocol.dart';
import 'snapshot_merge.dart';
import 'sync_revision.dart';

/// Exact immutable migration reference, not an authorization credential.
/// Contains no bearer token or school-record content.
class RevisionMigrationAnchor {
  const RevisionMigrationAnchor._({
    required this.tenant,
    required this.user,
    required this.itemId,
    required this.etag,
    required this.digest,
    required this.fingerprint,
    required this.rootId,
  });
  final String tenant, user, itemId, etag, digest, fingerprint, rootId;
  static final _hash = RegExp(r'^[a-f0-9]{64}$');

  static ({RevisionMigrationAnchor anchor, SyncRevision root}) prepare({
    required String tenant,
    required String user,
    required String itemId,
    required String etag,
    required String legacyRaw,
  }) {
    if (tenant.isEmpty ||
        user.isEmpty ||
        itemId.isEmpty ||
        etag.isEmpty ||
        utf8.encode(legacyRaw).length > SyncRevision.maxBytes) {
      throw const FormatException('Invalid legacy reference.');
    }
    final doc = JStudiosV080CloudDocument.parse(
      legacyRaw,
      tenant,
      user,
      JStudiosV080SafeMerger.keys.keys.toSet(),
    );
    if (doc.snapshot.isEmpty) {
      throw const FormatException(
        'Empty legacy snapshot requires separate initialization.',
      );
    }
    final digest = SyncRevision.digest(legacyRaw);
    // Exact bytes AND legacy file identity/version define the same
    // deterministic migration root on every client.
    final versionDigest = SyncRevision.digest(
      jsonEncode([itemId, etag, digest]),
    );
    final root = SyncRevision.create(
      JStudiosV080CloudDocument(
        tenantId: tenant,
        userId: user,
        snapshot: doc.snapshot,
        writer: 'skolary-migration-v1:$versionDigest',
        writtenAt: doc.writtenAt,
      ),
      [],
    );
    final anchor = RevisionMigrationAnchor._(
      tenant: tenant,
      user: user,
      itemId: itemId,
      etag: etag,
      digest: digest,
      fingerprint: doc.snapshot.fingerprint,
      rootId: root.id,
    );
    return (anchor: anchor, root: root);
  }

  String encode() => jsonEncode({
    'format': 'skolary-migration-anchor-v1',
    'tenant': tenant,
    'user': user,
    'itemId': itemId,
    'etag': etag,
    'digest': digest,
    'fingerprint': fingerprint,
    'rootId': rootId,
  });
  static RevisionMigrationAnchor decode(
    String raw, {
    required String tenant,
    required String user,
  }) {
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 8 ||
        v['format'] != 'skolary-migration-anchor-v1' ||
        tenant.isEmpty ||
        user.isEmpty ||
        v['tenant'] != tenant ||
        v['user'] != user ||
        [
          'itemId',
          'etag',
        ].any((k) => v[k] is! String || (v[k] as String).isEmpty) ||
        [
          'digest',
          'fingerprint',
          'rootId',
        ].any((k) => v[k] is! String || !_hash.hasMatch(v[k] as String))) {
      throw const FormatException('Invalid migration anchor.');
    }
    final result = RevisionMigrationAnchor._(
      tenant: tenant,
      user: user,
      itemId: v['itemId'] as String,
      etag: v['etag'] as String,
      digest: v['digest'] as String,
      fingerprint: v['fingerprint'] as String,
      rootId: v['rootId'] as String,
    );
    if (result.encode() != raw) {
      throw const FormatException('Noncanonical anchor.');
    }
    return result;
  }

  /// Conservative: even a metadata-only ETag change halts the cutover.
  /// A later legacy writer must never be treated as already migrated.
  bool matches({
    required String itemId,
    required String etag,
    required String raw,
  }) {
    if (this.itemId != itemId ||
        this.etag != etag ||
        digest != SyncRevision.digest(raw)) {
      return false;
    }
    try {
      return prepare(
            tenant: tenant,
            user: user,
            itemId: itemId,
            etag: etag,
            legacyRaw: raw,
          ).anchor.encode() ==
          encode();
    } catch (_) {
      return false;
    }
  }

  bool containsRoot(SyncRevisionGraph graph) {
    final root = graph[rootId];
    return root != null &&
        root.parents.isEmpty &&
        root.document.tenantId == tenant &&
        root.document.userId == user &&
        root.document.snapshot.fingerprint == fingerprint;
  }
}

enum RevisionMigrationStatus {
  readyForReview,
  localDiverged,
  legacyMissing,
  legacyChanged,
  pendingLegacyWrite,
  blocked,
}

class RevisionMigrationReview {
  const RevisionMigrationReview(this.status, {this.anchor, this.root});
  final RevisionMigrationStatus status;
  final RevisionMigrationAnchor? anchor;
  final SyncRevision? root;
  static RevisionMigrationReview compare({
    required String tenant,
    required String user,
    required JStudiosV080Snapshot local,
    required String? itemId,
    required String? etag,
    required String? legacyRaw,
    required bool pendingLegacyWrite,
    RevisionMigrationAnchor? previous,
  }) {
    if (pendingLegacyWrite) {
      return const RevisionMigrationReview(
        RevisionMigrationStatus.pendingLegacyWrite,
      );
    }
    if (itemId == null || etag == null || legacyRaw == null) {
      return RevisionMigrationReview(
        previous == null
            ? RevisionMigrationStatus.legacyMissing
            : RevisionMigrationStatus.legacyChanged,
      );
    }
    if (previous != null &&
        (!previous.matches(itemId: itemId, etag: etag, raw: legacyRaw) ||
            previous.tenant != tenant ||
            previous.user != user)) {
      return const RevisionMigrationReview(
        RevisionMigrationStatus.legacyChanged,
      );
    }
    try {
      final result = RevisionMigrationAnchor.prepare(
        tenant: tenant,
        user: user,
        itemId: itemId,
        etag: etag,
        legacyRaw: legacyRaw,
      );
      if (result.anchor.fingerprint != local.fingerprint) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.localDiverged,
        );
      }
      return RevisionMigrationReview(
        RevisionMigrationStatus.readyForReview,
        anchor: result.anchor,
        root: result.root,
      );
    } catch (_) {
      return const RevisionMigrationReview(RevisionMigrationStatus.blocked);
    }
  }
}
