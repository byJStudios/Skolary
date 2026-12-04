import 'dart:convert';

import 'snapshot_protocol.dart';
import 'sync_revision.dart';

/// Separate immutable genesis format in the *same* manifest slot as legacy
/// migration. Legacy clients must reject, not reinterpret, this format.
final class RevisionGenesisAnchor {
  const RevisionGenesisAnchor._({
    required this.tenant,
    required this.user,
    required this.drive,
    required this.root,
    required this.fingerprint,
    required this.rootId,
    required this.createdAt,
  });
  final String tenant, user, drive, root, fingerprint, rootId;
  final DateTime createdAt;
  static const format = 'skolary-revision-genesis-v1';
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static bool _identifier(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value.length <= 512 &&
      value.trim() == value &&
      !value.codeUnits.any((x) => x < 32 || x == 127);

  static ({RevisionGenesisAnchor anchor, SyncRevision revision}) prepare({
    required String tenant,
    required String user,
    required String drive,
    required String root,
    required JStudiosV080Snapshot snapshot,
    required DateTime createdAt,
  }) {
    if (![tenant, user, drive, root].every(_identifier)) {
      throw const FormatException('Invalid genesis identity or scope.');
    }
    final time = createdAt.toUtc();
    if (time.millisecondsSinceEpoch < 0) {
      throw const FormatException('Invalid genesis time.');
    }
    final revision = SyncRevision.create(
      JStudiosV080CloudDocument(
        tenantId: tenant,
        userId: user,
        snapshot: snapshot,
        writer:
            'skolary-genesis-v1:${SyncRevision.digest(jsonEncode([tenant, user, drive, root]))}',
        writtenAt: time,
      ),
      [],
    );
    return (
      anchor: RevisionGenesisAnchor._(
        tenant: tenant,
        user: user,
        drive: drive,
        root: root,
        fingerprint: snapshot.fingerprint,
        rootId: revision.id,
        createdAt: time,
      ),
      revision: revision,
    );
  }

  String encode() => jsonEncode({
    'format': format,
    'tenant': tenant,
    'user': user,
    'drive': drive,
    'root': root,
    'fingerprint': fingerprint,
    'rootId': rootId,
    'createdAt': createdAt.toIso8601String(),
  });

  static RevisionGenesisAnchor decode(
    String raw, {
    required String tenant,
    required String user,
  }) {
    if (raw.length > 8192) {
      throw const FormatException('Oversized genesis anchor.');
    }
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 8 ||
        v['format'] != format ||
        v['tenant'] != tenant ||
        v['user'] != user ||
        ![v['tenant'], v['user'], v['drive'], v['root']].every(_identifier) ||
        v['fingerprint'] is! String ||
        !_hash.hasMatch(v['fingerprint'] as String) ||
        v['rootId'] is! String ||
        !_hash.hasMatch(v['rootId'] as String) ||
        v['createdAt'] is! String) {
      throw const FormatException('Invalid genesis anchor.');
    }
    final time = DateTime.parse(v['createdAt'] as String).toUtc();
    if (time.millisecondsSinceEpoch < 0) {
      throw const FormatException('Invalid genesis time.');
    }
    final anchor = RevisionGenesisAnchor._(
      tenant: tenant,
      user: user,
      drive: v['drive'] as String,
      root: v['root'] as String,
      fingerprint: v['fingerprint'] as String,
      rootId: v['rootId'] as String,
      createdAt: time,
    );
    if (anchor.encode() != raw) {
      throw const FormatException('Noncanonical genesis anchor.');
    }
    return anchor;
  }

  SyncRevision reconstruct(JStudiosV080Snapshot snapshot) {
    final candidate = prepare(
      tenant: tenant,
      user: user,
      drive: drive,
      root: root,
      snapshot: snapshot,
      createdAt: createdAt,
    );
    if (candidate.anchor.encode() != encode()) {
      throw const FormatException('Genesis snapshot does not match anchor.');
    }
    return candidate.revision;
  }

  bool containsRoot(SyncRevisionGraph graph) {
    final revision = graph[rootId];
    if (revision == null || revision.parents.isNotEmpty) return false;
    try {
      return reconstruct(revision.document.snapshot).raw == revision.raw;
    } catch (_) {
      return false;
    }
  }
}
