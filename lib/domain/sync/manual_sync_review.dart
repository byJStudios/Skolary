import 'snapshot_merge.dart';
import 'snapshot_protocol.dart';

enum ManualSyncAction {
  identical,
  initialDownload,
  initialUpload,
  localChanges,
  cloudChanges,
  mergeCandidate,
  conflictingChanges,
  noCommonBase,
  cloudMissing,
  storageInvalid,
  pendingWrite,
}

/// Pure review only: nothing is imported, uploaded or marked synchronized.
class ManualSyncReview {
  const ManualSyncReview._(this.action, this.differences, this.hasVerifiedBase);
  final ManualSyncAction action;
  final List<SyncTableDifference> differences;
  final bool hasVerifiedBase;

  static ManualSyncReview compare({
    required JStudiosV080Snapshot local,
    required JStudiosV080Snapshot? cloud,
    required JStudiosV080Snapshot? verifiedBase,
    required bool baseInvalid,
    required bool pendingWrite,
    required bool cloudIdentityChanged,
  }) {
    final differences = <SyncTableDifference>[
      for (final name in JStudiosV080SafeMerger.keys.keys)
        SyncTableDifference(
          name,
          local.tables[name]?.length ?? 0,
          cloud?.tables[name]?.length,
          cloud == null
              ? null
              : JStudiosV080Snapshot(tables: {name: local.tables[name] ?? []})
                        .fingerprint !=
                    JStudiosV080Snapshot(
                      tables: {name: cloud.tables[name] ?? []},
                    ).fingerprint,
        ),
    ];
    bool valid(JStudiosV080Snapshot value) =>
        value.tables.length == JStudiosV080SafeMerger.keys.length &&
        value.tables.keys.toSet().containsAll(JStudiosV080SafeMerger.keys.keys);
    ManualSyncAction decide() {
      if (pendingWrite) return ManualSyncAction.pendingWrite;
      if (baseInvalid ||
          !valid(local) ||
          (cloud != null && !valid(cloud)) ||
          (verifiedBase != null && !valid(verifiedBase))) {
        return ManualSyncAction.storageInvalid;
      }
      if (cloud == null) {
        return verifiedBase != null
            ? ManualSyncAction.cloudMissing
            : ManualSyncAction.initialUpload;
      }
      // A file replacement is not a continuation of the old lineage,
      // even when the replacement happens to have the same records.
      if (cloudIdentityChanged) return ManualSyncAction.conflictingChanges;
      if (local.fingerprint == cloud.fingerprint) {
        return ManualSyncAction.identical;
      }
      if (verifiedBase == null) {
        return local.isEmpty
            ? ManualSyncAction.initialDownload
            : ManualSyncAction.noCommonBase;
      }
      if (local.fingerprint == verifiedBase.fingerprint) {
        return ManualSyncAction.cloudChanges;
      }
      if (cloud.fingerprint == verifiedBase.fingerprint) {
        return ManualSyncAction.localChanges;
      }
      return JStudiosV080SafeMerger.tryMerge(
                base: verifiedBase,
                local: local,
                cloud: cloud,
              ) ==
              null
          ? ManualSyncAction.conflictingChanges
          : ManualSyncAction.mergeCandidate;
    }

    return ManualSyncReview._(
      decide(),
      List.unmodifiable(differences),
      verifiedBase != null && !baseInvalid,
    );
  }
}

class SyncTableDifference {
  const SyncTableDifference(
    this.table,
    this.localRows,
    this.cloudRows,
    this.differs,
  );
  final String table;
  final int localRows;
  final int? cloudRows;

  /// A table-level content comparison, not a row identity or change history.
  final bool? differs;
}
