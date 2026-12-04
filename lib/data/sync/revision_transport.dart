import '../../domain/sync/sync_revision.dart';
import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_epoch_seal.dart';

/// Shared protocol boundary. No production transport is registered yet.
/// Implementations must authenticate and bind tenant/user before access.
abstract interface class RevisionTransport {
  String get tenantId;
  String get user;
  bool Function() get active;
  bool get allowsSyntheticBootstrap;
  Future<SyncRevisionGraph> load({Set<String> previouslySeen = const {}});
  Future<void> create(SyncRevision revision);
}

/// A single immutable account manifest, separate from the revision namespace.
/// Implementations must create with conflict=fail, never overwrite.
abstract interface class RevisionMigrationCloud implements RevisionTransport {
  Future<RevisionMigrationAnchor?> readManifest();
  Future<void> createManifest(RevisionMigrationAnchor anchor);
}

/// Separate content-addressed archive namespace. No deletion or rollover
/// capability is exposed, and the index is published last.
abstract interface class RevisionArchiveCloud {
  Future<SyncRevision?> readArchivedRevision(String id);
  Future<void> createArchivedRevision(SyncRevision revision);
  Future<RevisionHistoryCheckpoint?> readArchivedIndex(String id);
  Future<void> createArchivedIndex(RevisionHistoryCheckpoint checkpoint);
}

/// A sticky immutable witness, separate from legacy and revision data.
/// Any existing marker blocks writes, including malformed/mismatched bytes.
abstract interface class RevisionFreezeCloud {
  Future<bool> hasFreezeWitness();
  Future<void> createFreezeWitness(RevisionMigrationAnchor anchor);
}

/// Epoch preview boundary. Only nonce-scoped synthetic Graph implements it
/// today. A predecessor gets one immutable seal slot, not a mutable pointer.
abstract interface class RevisionEpochCloud {
  Future<RevisionEpochSeal?> readEpochSeal(String predecessor);
  Future<void> createEpochSeal(RevisionEpochSeal seal);
  Future<SyncRevisionGraph> loadSuccessor(
    RevisionEpochSeal seal, {
    Set<String> previouslySeen = const {},
  });
  Future<void> createSuccessor(RevisionEpochSeal seal, SyncRevision revision);
}
