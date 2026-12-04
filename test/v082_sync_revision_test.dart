import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

JStudiosV080Snapshot snap(String a, String b) => JStudiosV080Snapshot(
  tables: {
    for (final table in JStudiosV080SafeMerger.keys.keys)
      table: table == 'subjects'
          ? [
              {'id': 1, 'name': a},
              {'id': 2, 'name': b},
            ]
          : [],
  },
);
SyncRevision rev(
  String a,
  String b,
  List<String> parents, {
  String user = 'student',
}) => SyncRevision.create(
  JStudiosV080CloudDocument(
    tenantId: 'tenant',
    userId: user,
    writer: 'fixture',
    writtenAt: DateTime.utc(2026, 1, 1),
    snapshot: snap(a, b),
  ),
  parents,
);
SyncRevisionGraph graph(
  List<SyncRevision> items, {
  Set<String> seen = const {},
}) => SyncRevisionGraph(
  items,
  tenant: 'tenant',
  user: 'student',
  previouslySeen: seen,
);

void main() {
  final root = rev('A', 'B', []);
  final left = rev('Local A', 'B', [root.id]);
  final right = rev('A', 'Remote B', [root.id]);
  test('canonical immutable revisions roundtrip with exact digest', () {
    final parsed = SyncRevision.parse(
      left.raw,
      expectedId: left.id,
      tenant: 'tenant',
      user: 'student',
      tables: JStudiosV080SafeMerger.keys.keys.toSet(),
    );
    expect(parsed.filename, 'skolary-revision-v1-${left.id}.json');
    expect(
      parsed.document.snapshot.fingerprint,
      left.document.snapshot.fingerprint,
    );
    expect(parsed.parents, [root.id]);
    expect(() => parsed.parents.add(right.id), throwsUnsupportedError);
  });
  test('history append reserves headroom and retains all old revisions', () {
    final items = [root];
    final safeCount =
        SyncRevisionGraph.maxRevisions - SyncRevisionGraph.reservedRevisions;
    for (var i = 1; i < safeCount; i++) {
      items.add(rev('A$i', 'B', [items.last.id]));
    }
    final next = rev('Next', 'B', [items.last.id]);
    final previous = graph(items.take(safeCount - 1).toList());
    expect(previous.canAppend(items.last), isTrue);
    final full = graph(items);
    expect(full.nearCapacity, isTrue);
    expect(full.canAppend(next), isFalse);
    expect(full.canAppend(items.last), isTrue);
    expect(full.ids, items.map((item) => item.id).toSet());
    expect(
      full.historyBytes,
      items.fold<int>(0, (n, item) => n + utf8.encode(item.raw).length),
    );
  });
  test('tampering or foreign identity fails', () {
    expect(
      () => SyncRevision.parse(
        '${left.raw} ',
        expectedId: left.id,
        tenant: 'tenant',
        user: 'student',
        tables: JStudiosV080SafeMerger.keys.keys.toSet(),
      ),
      throwsFormatException,
    );
    expect(
      () => graph([rev('A', 'B', [], user: 'other')]),
      throwsFormatException,
    );
  });
  test('two independent writes survive in any listing order', () {
    for (final items in [
      [root, left, right],
      [right, left, root],
    ]) {
      final review = graph(items).review();
      expect(review.status, RevisionReviewStatus.mergeCandidate);
      expect(review.ancestor, root.id);
      expect(
        review.snapshot!.fingerprint,
        snap('Local A', 'Remote B').fingerprint,
      );
    }
  });
  test('same-row edits are conflict, no last-writer-wins', () {
    final other = rev('Remote A', 'B', [root.id]);
    expect(
      graph([root, left, other]).review().status,
      RevisionReviewStatus.conflict,
    );
  });
  test(
    'merge revision resolves both heads without replacing old revisions',
    () {
      final merge = rev('Local A', 'Remote B', [left.id, right.id]);
      final g = graph([root, left, right, merge]);
      expect(g.heads, [merge.id]);
      expect(g.ids.length, 4);
      expect(g.review().status, RevisionReviewStatus.singleHead);
    },
  );
  test('late concurrent third writer survives previous merge', () {
    final merge = rev('Local A', 'Remote B', [left.id, right.id]);
    final late = rev('Other A', 'B', [root.id]);
    expect(
      graph([root, left, right, merge, late]).review().status,
      RevisionReviewStatus.conflict,
    );
  });
  test('missing ancestry and disappearing previously seen files blocked', () {
    expect(() => graph([left]), throwsFormatException);
    expect(() => graph([root], seen: {left.id}), throwsFormatException);
    expect(() => graph([root, left, left]), throwsFormatException);
    expect(() => graph([root, rev('Other', 'B', [])]), throwsFormatException);
  });
  test(
    'multiple branches require explicit resolution, not arbitrary merge order',
    () {
      final third = rev('Other A', 'B', [root.id]);
      expect(
        graph([root, left, right, third]).review().status,
        RevisionReviewStatus.conflict,
      );
    },
  );
  test('ambiguous common ancestors fail closed', () {
    final m1 = rev('One', 'B', [left.id, right.id]);
    final m2 = rev('Two', 'B', [left.id, right.id]);
    expect(
      graph([root, left, right, m1, m2]).review().status,
      RevisionReviewStatus.conflict,
    );
  });
  test('empty graph does not infer a school snapshot', () {
    final result = graph([]).review();
    expect(result.status, RevisionReviewStatus.empty);
    expect(result.snapshot, isNull);
  });
  test('noncanonical parent array rejected even with correct digest', () {
    final data = jsonDecode(left.raw) as Map<String, dynamic>;
    data['parents'] = [root.id, root.id];
    final raw = jsonEncode(data);
    expect(
      () => SyncRevision.parse(
        raw,
        expectedId: SyncRevision.digest(raw),
        tenant: 'tenant',
        user: 'student',
        tables: JStudiosV080SafeMerger.keys.keys.toSet(),
      ),
      throwsFormatException,
    );
  });
}
