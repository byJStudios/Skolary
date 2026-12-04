import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/sync/revision_legacy_drift_review.dart';
import 'package:schul_manager_2/domain/sync/revision_history_checkpoint.dart';
import 'package:schul_manager_2/domain/sync/revision_replica_lineage.dart';
import 'package:schul_manager_2/domain/sync/revision_migration_anchor.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

const tenant = 'tenant-fixture', user = 'user-fixture';
JStudiosV080Snapshot snap(Map<int, String> names) => JStudiosV080Snapshot(
  tables: {
    for (final table in JStudiosV080SafeMerger.keys.keys)
      table: table == 'subjects'
          ? [
              for (final entry in names.entries)
                {'id': entry.key, 'name': entry.value},
            ]
          : [],
  },
);
JStudiosV080CloudDocument doc(JStudiosV080Snapshot snapshot) =>
    JStudiosV080CloudDocument(
      tenantId: tenant,
      userId: user,
      snapshot: snapshot,
      writer: 'fixture',
      writtenAt: DateTime.utc(2026),
    );
final initial = RevisionMigrationAnchor.prepare(
  tenant: tenant,
  user: user,
  itemId: 'legacy',
  etag: 'v1',
  legacyRaw: doc(snap({1: 'A'})).toJson(),
);
final root = initial.root;
SyncRevision child(Map<int, String> names, [SyncRevision? parent]) =>
    SyncRevision.create(doc(snap(names)), [(parent ?? root).id]);
SyncRevisionGraph graph(Iterable<SyncRevision> revisions) =>
    SyncRevisionGraph(revisions, tenant: tenant, user: user);

void main() {
  test('late legacy review preserves independent changes and cannot authorize write', () {
    final head = child({1: 'A', 2: 'Revision B'});
    final g = graph([root, head]);
    final lineage = RevisionReplicaLineage(head.id, g.ids);
    final legacy = (
      itemId: 'legacy',
      etag: 'v2',
      raw: doc(snap({1: 'Legacy A'})).toJson(),
    );
    final review = RevisionLegacyDriftReview.compare(
      anchor: initial.anchor,
      graph: g,
      lineage: lineage,
      local: head.document.snapshot,
      legacy: legacy,
    );
    expect(review.status, RevisionLegacyDriftStatus.mergeCandidate);
    expect(
      review.candidate!.fingerprint,
      snap({1: 'Legacy A', 2: 'Revision B'}).fingerprint,
    );
    expect(review.ticket, hasLength(64));
    final dirty = RevisionLegacyDriftReview.compare(
      anchor: initial.anchor,
      graph: g,
      lineage: lineage,
      local: snap({1: 'A', 2: 'Revision B', 3: 'Local C'}),
      legacy: legacy,
    );
    expect(dirty.status, RevisionLegacyDriftStatus.localDiverged);
    expect(dirty.candidate, isNull);
    expect(dirty.ticket, isNot(review.ticket));
  });
  test('late legacy row collision, metadata-only, deletion and multiple heads are distinct', () {
    final head = child({1: 'Revision A'});
    final g = graph([root, head]);
    RevisionLegacyDriftReview check(
      String? raw, {
      String etag = 'v2',
      SyncRevisionGraph? other,
    }) => RevisionLegacyDriftReview.compare(
      anchor: initial.anchor,
      graph: other ?? g,
      lineage: RevisionReplicaLineage(head.id, (other ?? g).ids),
      local: head.document.snapshot,
      legacy: raw == null ? null : (itemId: 'legacy', etag: etag, raw: raw),
    );
    expect(
      check(doc(snap({1: 'Legacy A'})).toJson()).status,
      RevisionLegacyDriftStatus.rowConflict,
    );
    expect(
      check(doc(snap({1: 'A'})).toJson()).status,
      RevisionLegacyDriftStatus.metadataOnly,
    );
    expect(
      check(doc(snap({1: 'A'})).toJson(), etag: 'v1').status,
      RevisionLegacyDriftStatus.unchanged,
    );
    expect(
      check(doc(snap({})).toJson()).status,
      RevisionLegacyDriftStatus.legacyEmpty,
    );
    expect(check(null).status, RevisionLegacyDriftStatus.legacyMissing);
    expect(
      check(
        doc(snap({1: 'Legacy A'})).toJson(),
        other: graph([
          root,
          head,
          child({1: 'Another A'}),
        ]),
      ).status,
      RevisionLegacyDriftStatus.multipleRevisionHeads,
    );
  });
  test('checkpoint exact archive verification and deterministic canonical encoding', () {
    final head = child({1: 'A', 2: 'B'});
    final g = graph([head, root]);
    final result = RevisionCheckpointReview.inspect(
      anchor: initial.anchor,
      graph: g,
      lineage: RevisionReplicaLineage(head.id, g.ids),
      local: head.document.snapshot,
      hasPending: false,
    );
    expect(result.status, RevisionCheckpointStatus.ready);
    final checkpoint = result.checkpoint!;
    final decoded = RevisionHistoryCheckpoint.decode(
      checkpoint.encode(),
      tenant: tenant,
      user: user,
      expectedId: checkpoint.id,
    );
    expect(decoded.bytes, g.historyBytes);
    expect(decoded.verifyArchive([head, root]), isTrue);
    expect(decoded.verifyArchive([root]), isFalse);
    expect(
      decoded.verifyArchive([
        root,
        head,
        child({1: 'A', 2: 'B', 3: 'C'}, head),
      ]),
      isFalse,
    );
    expect(decoded.verifyArchive([head, root, root]), isFalse);
    expect(
      () => RevisionHistoryCheckpoint.decode(
        checkpoint.encode(),
        tenant: tenant,
        user: 'other',
        expectedId: checkpoint.id,
      ),
      throwsFormatException,
    );
    final altered = jsonDecode(checkpoint.encode()) as Map<String, dynamic>;
    (altered['sizes'] as Map)[root.id] = root.byteLength + 1;
    final raw = jsonEncode(altered);
    expect(
      RevisionHistoryCheckpoint.decode(
        raw,
        tenant: tenant,
        user: user,
        expectedId: SyncRevision.digest(raw),
      ).verifyArchive([root, head]),
      isFalse,
    );
  });
  test('checkpoint refuses dirty, unresolved, missing-observation or multi-head state', () {
    final head = child({1: 'A', 2: 'B'}), other = child({1: 'A', 3: 'C'});
    final g = graph([root, head]);
    RevisionCheckpointStatus check({
      SyncRevisionGraph? override,
      RevisionReplicaLineage? lineage,
      JStudiosV080Snapshot? local,
      bool pending = false,
    }) => RevisionCheckpointReview.inspect(
      anchor: initial.anchor,
      graph: override ?? g,
      lineage: lineage ?? RevisionReplicaLineage(head.id, g.ids),
      local: local ?? head.document.snapshot,
      hasPending: pending,
    ).status;
    expect(check(pending: true), RevisionCheckpointStatus.unsettled);
    expect(
      check(local: snap({1: 'Dirty'})),
      RevisionCheckpointStatus.unsettled,
    );
    expect(
      check(lineage: RevisionReplicaLineage(root.id, [root.id])),
      RevisionCheckpointStatus.unsettled,
    );
    expect(
      check(override: graph([root, head, other])),
      RevisionCheckpointStatus.unsettled,
    );
    expect(check(override: graph([root])), RevisionCheckpointStatus.blocked);
  });
}
