import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/sync_revision.dart';
import '../backup/school_backup_service.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_migration_guard.dart';

/// Synthetic-only contract for first publication. A future real adapter must
/// pin identity, drive and root, prove absence of ALL revision artifacts, and
/// create the legacy file with conflict=fail, never replace or rename.
abstract interface class SyntheticInitialLegacyCloud {
  String get tenantId;
  String get user;
  bool get active;
  Future<InitialLegacyInventory> inspect();
  Future<void> createOnly({
    required String expectedDrive,
    required String expectedRoot,
    required String raw,
  });
}

class InitialLegacyInventory {
  const InitialLegacyInventory({
    required this.drive,
    required this.root,
    required this.legacy,
    required this.hasRevisionEvidence,
  });
  final String drive, root;
  final LegacyVersion? legacy;
  final bool hasRevisionEvidence;
  bool get vacant =>
      drive.isNotEmpty &&
      root.isNotEmpty &&
      legacy == null &&
      !hasRevisionEvidence;
}

class InitialLegacyReview {
  const InitialLegacyReview._(
    this._owner,
    this._raw,
    this.fingerprint,
    this.drive,
    this.root,
  );
  final SyntheticInitialLegacyPublisher _owner;
  final String _raw, fingerprint, drive, root;
  String get digest => SyncRevision.digest(_raw);
}

enum InitialLegacyStatus {
  confirmed,
  reviewRequired,
  uncertain,
  competing,
  localChanged,
  blocked,
}

class InitialLegacyResult {
  const InitialLegacyResult(this.status, {this.anchor});
  final InitialLegacyStatus status;
  final RevisionMigrationAnchor? anchor;
}

/// No production adapter or UI registration. This proves the receipt and
/// recovery protocol against a real SQLite journal with synthetic data.
/// Missing remote content alone never proves that an account is new.
class SyntheticInitialLegacyPublisher {
  SyntheticInitialLegacyPublisher({
    required this.cloud,
    required this.repository,
    required this.storage,
    required this.authorized,
    required this.legacyQuiescent,
    required this.pendingLegacyWrite,
  }) {
    if (!cloud.tenantId.startsWith('synthetic-') ||
        !cloud.user.startsWith('synthetic-') ||
        !storage.isRevisionStore ||
        repository.accountScope !=
            JStudiosSchoolRepository.scopedFileName(
              cloud.tenantId,
              cloud.user,
            ) ||
        repository.accountScope != 'school_${storage.scope}.sqlite') {
      throw ArgumentError('Foreign or non-synthetic initialization scope.');
    }
  }

  final SyntheticInitialLegacyCloud cloud;
  final JStudiosSchoolRepository repository;
  final SqliteSyncStorage storage;
  final bool Function() authorized, legacyQuiescent;
  final Future<bool> Function() pendingLegacyWrite;
  bool _busy = false;

  bool get _active => cloud.active && authorized() && legacyQuiescent();
  Future<bool> _eligible() async =>
      _active &&
      !await pendingLegacyWrite() &&
      !await storage.migrationFrozen(storage.scope) &&
      await storage.readMigrationJournal(storage.scope) == null &&
      await storage.readBase(storage.scope) == null &&
      await storage.readPendingWrite(storage.scope) == null &&
      _active;

  Future<JStudiosV080Snapshot> _snapshot() async =>
      JStudiosV080Snapshot(tables: await repository.exportSyncTables());

  bool _sameRoot(InitialLegacyInventory state, String drive, String root) =>
      state.drive == drive && state.root == root;

  /// Creates an in-memory candidate only; no journal write or cloud mutation.
  Future<InitialLegacyReview?> inspect() async {
    if (_busy) return null;
    _busy = true;
    try {
      if (!await _eligible() ||
          await storage.readInitialLegacyAttempt(storage.scope) != null) {
        return null;
      }
      final first = await cloud.inspect();
      if (!first.vacant || !_active) return null;
      final snapshot = await _snapshot();
      // An empty account can stay local until the first real record exists.
      // The existing migration anchor deliberately rejects empty legacy data.
      if (snapshot.isEmpty) return null;
      await repository.validateBackupTables(
        snapshot.tables,
        expectedLocalFingerprint: snapshot.fingerprint,
      );
      final fresh = await cloud.inspect();
      if (!fresh.vacant ||
          !_sameRoot(fresh, first.drive, first.root) ||
          !await _eligible() ||
          (await _snapshot()).fingerprint != snapshot.fingerprint) {
        return null;
      }
      final random = Random.secure();
      final nonce = List.generate(
        16,
        (_) => random.nextInt(256),
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final raw = JStudiosV080CloudDocument(
        tenantId: cloud.tenantId,
        userId: cloud.user,
        writer: 'skolary-initial-v1:$nonce',
        writtenAt: DateTime.now().toUtc(),
        snapshot: snapshot,
      ).toJson();
      if (utf8.encode(raw).length > SyncRevision.maxBytes) return null;
      return InitialLegacyReview._(
        this,
        raw,
        snapshot.fingerprint,
        first.drive,
        first.root,
      );
    } catch (_) {
      return null;
    } finally {
      _busy = false;
    }
  }

  String _receipt(InitialLegacyReview review) => jsonEncode({
    'format': 'skolary-initial-legacy-attempt-v1',
    'tenant': cloud.tenantId,
    'user': cloud.user,
    'drive': review.drive,
    'root': review.root,
    'fingerprint': review.fingerprint,
    'digest': review.digest,
  });

  /// One explicit attempt, only after authenticating the independently saved
  /// encrypted backup. The journal stores hashes, not records or passwords.
  /// No retry of an uncertain or interrupted request is available.
  Future<InitialLegacyResult> publish(
    InitialLegacyReview review, {
    required Uint8List backup,
    required String password,
  }) async {
    const required = InitialLegacyResult(InitialLegacyStatus.reviewRequired);
    if (_busy || !identical(review._owner, this)) return required;
    _busy = true;
    var claimed = false;
    try {
      if (!await _eligible() ||
          await storage.readInitialLegacyAttempt(storage.scope) != null) {
        return required;
      }
      final plan = await SchoolBackupService(repository)
          .prepare(backup, password);
      if (!plan.unchanged ||
          (await _snapshot()).fingerprint != review.fingerprint ||
          !_active) {
        return required;
      }
      final fresh = await cloud.inspect();
      if (!fresh.vacant ||
          !_sameRoot(fresh, review.drive, review.root) ||
          !await _eligible() ||
          (await _snapshot()).fingerprint != review.fingerprint) {
        return required;
      }
      await storage.claimInitialLegacyAttempt(
        storage.scope,
        utf8.encode(_receipt(review)),
      );
      claimed = true;
      // Recheck after durable claim; a race is never retried automatically.
      final finalState = await cloud.inspect();
      if (!finalState.vacant ||
          !_sameRoot(finalState, review.drive, review.root) ||
          !await _eligible() ||
          (await _snapshot()).fingerprint != review.fingerprint ||
          !_active) {
        return const InitialLegacyResult(InitialLegacyStatus.blocked);
      }
      try {
        await cloud.createOnly(
          expectedDrive: review.drive,
          expectedRoot: review.root,
          raw: review._raw,
        );
      } catch (_) {
        // A timeout or response loss is not evidence that nothing was written.
      }
      return await _reconcile();
    } catch (_) {
      return claimed
          ? const InitialLegacyResult(InitialLegacyStatus.uncertain)
          : required;
    } finally {
      _busy = false;
    }
  }

  /// Read-back only, including after process restart. Never replays creation.
  Future<InitialLegacyResult> reconcile() async {
    if (_busy) return const InitialLegacyResult(InitialLegacyStatus.blocked);
    _busy = true;
    try {
      return await _reconcile();
    } catch (_) {
      return const InitialLegacyResult(InitialLegacyStatus.uncertain);
    } finally {
      _busy = false;
    }
  }

  Future<InitialLegacyResult> _reconcile() async {
    const blocked = InitialLegacyResult(InitialLegacyStatus.blocked);
    if (!await _eligible()) return blocked;
    final raw = await storage.readInitialLegacyAttempt(storage.scope);
    if (raw == null) return blocked;
    final receipt = jsonDecode(raw);
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (receipt is! Map<String, dynamic> ||
        receipt.length != 7 ||
        receipt['format'] != 'skolary-initial-legacy-attempt-v1' ||
        receipt['tenant'] != cloud.tenantId ||
        receipt['user'] != cloud.user ||
        [
          'drive',
          'root',
          'fingerprint',
          'digest',
        ].any((k) => receipt[k] is! String || (receipt[k] as String).isEmpty) ||
        !hash.hasMatch(receipt['fingerprint'] as String) ||
        !hash.hasMatch(receipt['digest'] as String)) {
      return blocked;
    }
    final fresh = await cloud.inspect();
    if (!_active ||
        fresh.hasRevisionEvidence ||
        !_sameRoot(
          fresh,
          receipt['drive'] as String,
          receipt['root'] as String,
        )) {
      return blocked;
    }
    final version = fresh.legacy;
    if (version == null) {
      return const InitialLegacyResult(InitialLegacyStatus.uncertain);
    }
    if (SyncRevision.digest(version.raw) != receipt['digest']) {
      return const InitialLegacyResult(InitialLegacyStatus.competing);
    }
    final prepared = RevisionMigrationAnchor.prepare(
      tenant: cloud.tenantId,
      user: cloud.user,
      itemId: version.itemId,
      etag: version.etag,
      legacyRaw: version.raw,
    );
    if (prepared.anchor.fingerprint != receipt['fingerprint']) return blocked;
    if ((await _snapshot()).fingerprint != prepared.anchor.fingerprint) {
      return const InitialLegacyResult(InitialLegacyStatus.localChanged);
    }
    final last = await cloud.inspect();
    final lastVersion = last.legacy;
    if (last.hasRevisionEvidence ||
        !_sameRoot(last, fresh.drive, fresh.root) ||
        lastVersion == null ||
        !prepared.anchor.matches(
          itemId: lastVersion.itemId,
          etag: lastVersion.etag,
          raw: lastVersion.raw,
        ) ||
        !await _eligible() ||
        (await _snapshot()).fingerprint != prepared.anchor.fingerprint ||
        !_active) {
      return blocked;
    }
    // This is only an anchor for a new explicit migration review. No manifest,
    // revision, local base or pending merge is established here.
    return InitialLegacyResult(
      InitialLegacyStatus.confirmed,
      anchor: prepared.anchor,
    );
  }
}
