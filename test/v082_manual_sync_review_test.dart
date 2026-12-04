import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/sync/manual_sync_review.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';

JStudiosV080Snapshot snap([String? a, String? b]) => JStudiosV080Snapshot(
  tables: {
    for (final table in JStudiosV080SafeMerger.keys.keys)
      table: table == 'subjects'
          ? [
              if (a != null) {'id': 1, 'name': a},
              if (b != null) {'id': 2, 'name': b},
            ]
          : [],
  },
);
ManualSyncReview plan(
  JStudiosV080Snapshot local,
  JStudiosV080Snapshot? cloud, {
  JStudiosV080Snapshot? base,
  bool invalid = false,
  bool pending = false,
  bool replaced = false,
}) => ManualSyncReview.compare(
  local: local,
  cloud: cloud,
  verifiedBase: base,
  baseInvalid: invalid,
  pendingWrite: pending,
  cloudIdentityChanged: replaced,
);
void main() {
  final base = snap('A', 'B');
  final local = snap('Local A', 'B');
  final remote = snap('A', 'Cloud B');
  test('all decision states use only a verified shared ancestor', () {
    expect(plan(base, base).action, ManualSyncAction.identical);
    expect(plan(snap(), base).action, ManualSyncAction.initialDownload);
    expect(plan(base, null).action, ManualSyncAction.initialUpload);
    expect(plan(local, base, base: base).action, ManualSyncAction.localChanges);
    expect(
      plan(base, remote, base: base).action,
      ManualSyncAction.cloudChanges,
    );
    expect(
      plan(local, remote, base: base).action,
      ManualSyncAction.mergeCandidate,
    );
    expect(
      plan(local, snap('Cloud A', 'B'), base: base).action,
      ManualSyncAction.conflictingChanges,
    );
    expect(plan(local, remote).action, ManualSyncAction.noCommonBase);
    expect(plan(local, null, base: base).action, ManualSyncAction.cloudMissing);
    expect(
      plan(base, base, invalid: true).action,
      ManualSyncAction.storageInvalid,
    );
    expect(
      plan(base, base, pending: true).action,
      ManualSyncAction.pendingWrite,
    );
    expect(
      plan(base, base, base: base, replaced: true).action,
      ManualSyncAction.conflictingChanges,
    );
  });
  test('same row counts do not imply equal content', () {
    final diff = plan(
      local,
      base,
    ).differences.singleWhere((d) => d.table == 'subjects');
    expect(diff.localRows, diff.cloudRows);
    expect(diff.differs, isTrue);
    expect(
      plan(base, null).differences.every((d) => d.differs == null),
      isTrue,
    );
  });
  test('invalid table sets never produce an allowed plan', () {
    final broken = JStudiosV080Snapshot(tables: {'subjects': []});
    expect(plan(broken, base).action, ManualSyncAction.storageInvalid);
    expect(plan(base, broken).action, ManualSyncAction.storageInvalid);
    expect(
      plan(base, base, base: broken).action,
      ManualSyncAction.storageInvalid,
    );
  });
}
