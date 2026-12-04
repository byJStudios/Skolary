import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/sync_revision.dart';
import 'revision_transport.dart';

typedef LegacyVersion = ({String itemId, String etag, String raw});
typedef LegacyVersionReader = Future<LegacyVersion?> Function();

/// A guard for a later coordinated cutover. It does not create the migration
/// root or mutate legacy storage. Legacy writes and immutable writes can race,
/// but neither is lost: the next check freezes revision sync on drift.
class MigrationGuardedRevisionTransport implements RevisionTransport {
  MigrationGuardedRevisionTransport({
    required this.inner,
    required this.anchor,
    required this.readLegacy,
    this.onDrift,
    this.onConfirmedDrift,
  }) {
    if (inner.tenantId != anchor.tenant || inner.user != anchor.user) {
      throw ArgumentError('Foreign migration reference.');
    }
  }
  final RevisionTransport inner;
  final RevisionMigrationAnchor anchor;
  final LegacyVersionReader readLegacy;
  final Future<void> Function()? onDrift;
  final Future<void> Function()? onConfirmedDrift;
  bool _frozen = false;
  @override
  String get tenantId => inner.tenantId;
  @override
  String get user => inner.user;
  @override
  bool Function() get active =>
      () => !_frozen && inner.active();
  @override
  bool get allowsSyntheticBootstrap => false;

  Future<void> _freeze({bool remoteWitness = false}) async {
    _frozen = true;
    if (inner.active()) {
      // If local persistence fails the session still stays frozen.
      try {
        await onDrift?.call();
        if (!remoteWitness) await onConfirmedDrift?.call();
      } catch (_) {}
    }
    throw const LegacyRevisionChanged();
  }

  Future<void> verifyLegacy() async {
    if (_frozen) throw const LegacyRevisionChanged();
    if (!active()) throw StateError('Session ended.');
    final cloud = inner;
    if (cloud is RevisionFreezeCloud &&
        await (cloud as RevisionFreezeCloud).hasFreezeWitness()) {
      await _freeze(remoteWitness: true);
    }
    if (cloud is RevisionMigrationCloud &&
        (await cloud.readManifest())?.encode() != anchor.encode()) {
      await _freeze();
    }
    LegacyVersion? version;
    try {
      version = await readLegacy();
    } on LegacyRevisionChanged {
      await _freeze();
    }
    if (!active()) throw StateError('Session ended.');
    if (version == null ||
        !anchor.matches(
          itemId: version.itemId,
          etag: version.etag,
          raw: version.raw,
        )) {
      await _freeze();
    }
  }

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    await verifyLegacy();
    final graph = await inner.load(previouslySeen: previouslySeen);
    if (!anchor.containsRoot(graph)) await _freeze();
    await verifyLegacy();
    return graph;
  }

  @override
  Future<void> create(SyncRevision revision) async {
    if (revision.document.tenantId != tenantId ||
        revision.document.userId != user ||
        revision.parents.isEmpty) {
      throw StateError(
        'Migration root cannot be written through active guard.',
      );
    }
    final graph = await load();
    if (!graph.ids.containsAll(revision.parents)) {
      throw StateError('Unknown revision parent.');
    }
    if (!graph.canAppend(revision)) {
      throw StateError('Revision history capacity requires review.');
    }
    await verifyLegacy();
    await inner.create(revision);
    // If a b34 device writes while this request is in flight, leave the
    // immutable revision intact and report uncertainty, not success.
    await verifyLegacy();
  }
}

class LegacyRevisionChanged implements Exception {
  const LegacyRevisionChanged();
}
