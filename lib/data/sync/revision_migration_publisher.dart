import 'dart:convert';

import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/sync_revision.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_migration_guard.dart';
import 'revision_transport.dart';

enum MigrationPublicationStatus {
  complete,
  manifestUnconfirmed,
  rootUnconfirmed,
  competingManifest,
  legacyChanged,
  reviewRequired,
  blocked,
  busy,
}

enum RevisionJoinStatus {
  readyCurrent,
  readyLegacy,
  readyEmpty,
  missing,
  diverged,
  conflict,
  blocked,
}

/// A fresh exact graph and local-snapshot review, without any remote mutation.
class RevisionJoinReview {
  const RevisionJoinReview(this.status)
    : anchor = null,
      head = null,
      base = null,
      localFingerprint = null,
      seen = const {},
      localEmpty = false;
  RevisionJoinReview._({
    required this.status,
    required this.anchor,
    required this.head,
    required this.base,
    required this.localFingerprint,
    required Set<String> seen,
    required this.localEmpty,
  }) : seen = Set.unmodifiable(seen);
  final RevisionJoinStatus status;
  final RevisionMigrationAnchor? anchor;
  final String? head, base, localFingerprint;
  final Set<String> seen;
  final bool localEmpty;
  bool get ready =>
      status == RevisionJoinStatus.readyCurrent ||
      status == RevisionJoinStatus.readyLegacy ||
      status == RevisionJoinStatus.readyEmpty;
  bool get requiresBackup => ready && !localEmpty;
  String? get ticket => ready
      ? SyncRevision.digest(
          jsonEncode({
            'status': status.name,
            'anchor': anchor!.encode(),
            'head': head,
            'base': base,
            'local': localFingerprint,
            'empty': localEmpty,
            'seen': seen.toList()..sort(),
          }),
        )
      : null;
}

enum _Phase {
  prepared,
  manifestAttempted,
  manifestVerified,
  rootAttempted,
  complete,
}

class _Journal {
  const _Journal(this.anchor, this.phase);
  final RevisionMigrationAnchor anchor;
  final _Phase phase;
  String encode() => jsonEncode({
    'format': 'skolary-migration-journal-v1',
    'anchor': anchor.encode(),
    'phase': phase.name,
  });
  static _Journal decode(String raw, RevisionMigrationCloud cloud) {
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value.length != 3 ||
        value['format'] != 'skolary-migration-journal-v1' ||
        value['anchor'] is! String ||
        value['phase'] is! String) {
      throw const FormatException('Invalid migration journal.');
    }
    final result = _Journal(
      RevisionMigrationAnchor.decode(
        value['anchor'] as String,
        tenant: cloud.tenantId,
        user: cloud.user,
      ),
      _Phase.values.byName(value['phase'] as String),
    );
    if (result.encode() != raw) {
      throw const FormatException('Noncanonical journal.');
    }
    return result;
  }
}

/// Explicitly reviewed, create-only publication of one migration manifest and
/// its deterministic root. No legacy write, local import or automatic retry.
/// Recovery after an ambiguous request only reads back the exact artifact.
/// Not registered by the application shell.
class RevisionMigrationPublisher {
  RevisionMigrationPublisher({
    required this.cloud,
    required this.storage,
    required this.inspect,
    required this.mayPublish,
  }) {
    final expected = JStudiosSchoolRepository.scopedFileName(
      cloud.tenantId,
      cloud.user,
    );
    if (!storage.isRevisionStore ||
        expected != 'school_${storage.scope}.sqlite') {
      throw ArgumentError('Foreign migration journal.');
    }
  }

  final RevisionMigrationCloud cloud;
  final SqliteSyncStorage storage;
  final Future<RevisionMigrationReview> Function() inspect;
  final bool Function() mayPublish;
  bool _busy = false;

  bool get _active => cloud.active() && mayPublish();
  void _requireActive() {
    if (!_active) throw StateError('Migration authorization ended.');
  }

  Future<void> _verifyReview(RevisionMigrationAnchor anchor) async {
    _requireActive();
    final review = await inspect();
    _requireActive();
    if (review.status != RevisionMigrationStatus.readyForReview ||
        review.anchor?.encode() != anchor.encode() ||
        review.root?.id != anchor.rootId) {
      throw const LegacyRevisionChanged();
    }
  }

  /// Read-only marker; a completed journal must also have its atomic base.
  Future<RevisionMigrationAnchor?> completedAnchor() async {
    if (_busy || !_active) return null;
    final raw = await storage.readMigrationJournal(storage.scope);
    if (raw == null) return null;
    final journal = _Journal.decode(raw, cloud);
    final lineage = RevisionReplicaLineage.decode(
      await storage.readBase(storage.scope),
    );
    if (journal.phase != _Phase.complete ||
        !lineage.seen.contains(journal.anchor.rootId) ||
        !_active) {
      return null;
    }
    return journal.anchor;
  }

  /// For a sealed predecessor only: use the preserved original lineage
  /// receipt to locate its immutable anchor after successor adoption.
  /// The account epoch publisher independently verifies the seal and receipt.
  Future<RevisionMigrationAnchor?> completedEpochPredecessor() async {
    if (_busy || !_active) return null;
    final raw = await storage.readMigrationJournal(storage.scope);
    if (raw == null) return null;
    final journal = _Journal.decode(raw, cloud);
    if (journal.phase != _Phase.complete) return null;
    final receipt = await storage.readEpochAdoption(
      storage.scope,
      journal.anchor.rootId,
    );
    if (receipt == null) return completedAnchor();
    final value = jsonDecode(receipt);
    if (value is! Map<String, dynamic> ||
        !const {
          'skolary-epoch-adoption-v1',
          'skolary-epoch-receive-adoption-v1',
          'skolary-epoch-carry-adoption-v1',
          'skolary-epoch-bridge-adoption-v1',
        }.contains(value['format']) ||
        value['oldBase'] is! String) {
      return null;
    }
    final lineage = RevisionReplicaLineage.decode(value['oldBase'] as String);
    return lineage.seen.contains(journal.anchor.rootId) && _active
        ? journal.anchor
        : null;
  }

  Future<bool> _freshJoinJournal() async =>
      !await storage.migrationFrozen(storage.scope) &&
      await storage.readMigrationJournal(storage.scope) == null &&
      await storage.readBase(storage.scope) == null &&
      await storage.readPendingWrite(storage.scope) == null;

  Future<RevisionJoinReview> inspectExisting({
    required JStudiosSchoolRepository repository,
    required LegacyVersionReader readLegacy,
  }) async {
    if (_busy || !_active) {
      return const RevisionJoinReview(RevisionJoinStatus.blocked);
    }
    _busy = true;
    try {
      return await _inspectExisting(repository, readLegacy);
    } catch (_) {
      return const RevisionJoinReview(RevisionJoinStatus.blocked);
    } finally {
      _busy = false;
    }
  }

  Future<RevisionJoinReview> _inspectExisting(
    JStudiosSchoolRepository repository,
    LegacyVersionReader readLegacy,
  ) async {
    const blocked = RevisionJoinReview(RevisionJoinStatus.blocked);
    _requireActive();
    if (repository.accountScope != 'school_${storage.scope}.sqlite' ||
        !await _freshJoinJournal() ||
        cloud is! RevisionFreezeCloud) {
      return blocked;
    }
    final freeze = cloud as RevisionFreezeCloud;
    if (await freeze.hasFreezeWitness()) return blocked;
    final anchor = await cloud.readManifest();
    if (anchor == null) {
      return const RevisionJoinReview(RevisionJoinStatus.missing);
    }
    final legacy = await readLegacy();
    if (legacy == null ||
        !anchor.matches(
          itemId: legacy.itemId,
          etag: legacy.etag,
          raw: legacy.raw,
        )) {
      return blocked;
    }
    final graph = await cloud.load();
    if (!anchor.containsRoot(graph)) return blocked;
    if (graph.heads.length != 1) {
      return const RevisionJoinReview(RevisionJoinStatus.conflict);
    }
    final head = graph[graph.heads.single]!;
    final local = JStudiosV080Snapshot(
      tables: await repository.exportSyncTables(),
    );
    final localFingerprint = local.fingerprint;
    final RevisionJoinStatus status;
    final String? base;
    if (localFingerprint == head.document.snapshot.fingerprint) {
      status = RevisionJoinStatus.readyCurrent;
      base = head.id;
    } else if (localFingerprint == anchor.fingerprint) {
      status = RevisionJoinStatus.readyLegacy;
      base = anchor.rootId;
    } else if (local.isEmpty) {
      status = RevisionJoinStatus.readyEmpty;
      base = null;
    } else {
      return const RevisionJoinReview(RevisionJoinStatus.diverged);
    }
    await repository.validateBackupTables(
      head.document.snapshot.tables,
      expectedLocalFingerprint: localFingerprint,
    );
    final fresh = await cloud.load(previouslySeen: graph.ids);
    if (fresh.ids.length != graph.ids.length ||
        !fresh.ids.containsAll(graph.ids) ||
        fresh.heads.length != 1 ||
        fresh.heads.single != head.id ||
        (await cloud.readManifest())?.encode() != anchor.encode() ||
        await freeze.hasFreezeWitness() ||
        await readLegacy() != legacy ||
        JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                .fingerprint !=
            localFingerprint ||
        !await _freshJoinJournal() ||
        !_active) {
      return blocked;
    }
    return RevisionJoinReview._(
      status: status,
      anchor: anchor,
      head: head.id,
      base: base,
      localFingerprint: localFingerprint,
      seen: graph.ids,
      localEmpty: local.isEmpty,
    );
  }

  /// Atomically adopt only an existing verified graph. No remote create or
  /// local school-table import is performed, even for an empty device.
  Future<MigrationPublicationStatus> adoptExisting({
    required RevisionJoinReview approved,
    required JStudiosSchoolRepository repository,
    required LegacyVersionReader readLegacy,
  }) async {
    if (_busy) return MigrationPublicationStatus.busy;
    if (!_active || !approved.ready) {
      return MigrationPublicationStatus.reviewRequired;
    }
    _busy = true;
    try {
      final fresh = await _inspectExisting(repository, readLegacy);
      if (!fresh.ready || fresh.ticket != approved.ticket) {
        return MigrationPublicationStatus.reviewRequired;
      }
      _requireActive();
      await storage.completeMigrationJournal(
        storage.scope,
        expected: null,
        journalBytes: utf8.encode(
          _Journal(fresh.anchor!, _Phase.complete).encode(),
        ),
        baseBytes: utf8.encode(
          RevisionReplicaLineage(fresh.base, fresh.seen).encode(),
        ),
      );
      _requireActive();
      return MigrationPublicationStatus.complete;
    } catch (_) {
      return MigrationPublicationStatus.blocked;
    } finally {
      _busy = false;
    }
  }

  Future<MigrationPublicationStatus> publish(
    RevisionMigrationReview approved,
  ) async {
    if (_busy) return MigrationPublicationStatus.busy;
    if (!_active ||
        approved.status != RevisionMigrationStatus.readyForReview ||
        approved.anchor == null ||
        approved.root == null) {
      return MigrationPublicationStatus.reviewRequired;
    }
    _busy = true;
    final anchor = approved.anchor!;
    final root = approved.root!;
    try {
      if (anchor.tenant != cloud.tenantId ||
          anchor.user != cloud.user ||
          root.id != anchor.rootId ||
          root.parents.isNotEmpty ||
          !anchor.containsRoot(
            SyncRevisionGraph([root], tenant: cloud.tenantId, user: cloud.user),
          )) {
        return MigrationPublicationStatus.blocked;
      }
      await _verifyReview(anchor);
      final scope = storage.scope;
      final freezeCloud = cloud;
      if (freezeCloud is RevisionFreezeCloud &&
          await (freezeCloud as RevisionFreezeCloud).hasFreezeWitness()) {
        return MigrationPublicationStatus.legacyChanged;
      }
      if (await storage.migrationFrozen(scope)) {
        return MigrationPublicationStatus.legacyChanged;
      }
      var raw = await storage.readMigrationJournal(scope);
      var journal = raw == null ? null : _Journal.decode(raw, cloud);
      if (journal != null && journal.anchor.encode() != anchor.encode()) {
        return MigrationPublicationStatus.competingManifest;
      }

      Future<void> advance(_Phase phase) async {
        _requireActive();
        final next = _Journal(anchor, phase);
        await storage.advanceMigrationJournal(
          scope,
          expected: raw,
          bytes: utf8.encode(next.encode()),
        );
        raw = next.encode();
        journal = next;
        _requireActive();
      }

      // Existing graph without a manifest is not a valid migration.
      var manifest = await cloud.readManifest();
      final previous = journal?.phase == _Phase.complete
          ? RevisionReplicaLineage.decode(await storage.readBase(scope)).seen
          : <String>{};
      var graph = await cloud.load(previouslySeen: previous);
      _requireActive();
      if (manifest != null && manifest.encode() != anchor.encode()) {
        return MigrationPublicationStatus.competingManifest;
      }
      if (graph.ids.isNotEmpty &&
          (manifest == null || !anchor.containsRoot(graph))) {
        return MigrationPublicationStatus.blocked;
      }

      if (journal == null) await advance(_Phase.prepared);
      if (manifest == null) {
        if (journal!.phase != _Phase.prepared) {
          return MigrationPublicationStatus.manifestUnconfirmed;
        }
        await _verifyReview(anchor);
        await advance(_Phase.manifestAttempted);
        await _verifyReview(anchor);
        try {
          await cloud.createManifest(anchor);
        } catch (_) {
          // A lost response is not permission for another upload.
        }
        _requireActive();
        manifest = await cloud.readManifest();
      }
      if (manifest == null) {
        return MigrationPublicationStatus.manifestUnconfirmed;
      }
      if (manifest.encode() != anchor.encode()) {
        return MigrationPublicationStatus.competingManifest;
      }
      await _verifyReview(anchor);

      if (journal!.phase.index < _Phase.manifestVerified.index) {
        await advance(_Phase.manifestVerified);
      }
      graph = await cloud.load(previouslySeen: previous);
      _requireActive();
      if (graph.ids.isNotEmpty && !anchor.containsRoot(graph)) {
        return MigrationPublicationStatus.blocked;
      }
      if (!anchor.containsRoot(graph)) {
        if (journal!.phase != _Phase.manifestVerified) {
          return MigrationPublicationStatus.rootUnconfirmed;
        }
        await _verifyReview(anchor);
        if ((await cloud.readManifest())?.encode() != anchor.encode()) {
          return MigrationPublicationStatus.competingManifest;
        }
        await advance(_Phase.rootAttempted);
        await _verifyReview(anchor);
        try {
          await cloud.create(root);
        } catch (_) {
          // Read-only reconciliation, including on the next launch.
        }
        _requireActive();
        graph = await cloud.load(previouslySeen: previous);
      }
      if (!anchor.containsRoot(graph) || graph[root.id]?.raw != root.raw) {
        return MigrationPublicationStatus.rootUnconfirmed;
      }
      if ((await cloud.readManifest())?.encode() != anchor.encode()) {
        return MigrationPublicationStatus.competingManifest;
      }
      await _verifyReview(anchor);
      if (freezeCloud is RevisionFreezeCloud &&
          await (freezeCloud as RevisionFreezeCloud).hasFreezeWitness()) {
        return MigrationPublicationStatus.legacyChanged;
      }
      if (journal!.phase != _Phase.complete) {
        _requireActive();
        await storage.completeMigrationJournal(
          scope,
          expected: raw!,
          journalBytes: utf8.encode(_Journal(anchor, _Phase.complete).encode()),
          baseBytes: utf8.encode(
            RevisionReplicaLineage(root.id, graph.ids).encode(),
          ),
        );
        _requireActive();
      } else if (await storage.readBase(scope) == null) {
        return MigrationPublicationStatus.blocked;
      }
      return MigrationPublicationStatus.complete;
    } on LegacyRevisionChanged {
      return MigrationPublicationStatus.legacyChanged;
    } catch (_) {
      return MigrationPublicationStatus.blocked;
    } finally {
      _busy = false;
    }
  }
}
