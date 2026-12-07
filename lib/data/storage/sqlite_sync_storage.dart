import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqlite;

import 'sync_storage.dart';
import 'school_database_location.dart';
import '../sync/private_web_sync_baseline.dart';

import 'package:flutter/foundation.dart';

enum RevisionStartupStorage { unselected, locked, unavailable }

/// Explicitly injected SQLite storage for isolated browser integration tests.
/// A separate database per account avoids mixing merge bases and school data.
/// This is origin-local recovery only; it is NOT an external encrypted backup.
class SqliteSyncStorage
    implements SyncStorage, SyncPendingWriteStorage, PrivateWebBaselineStorage {
  SqliteSyncStorage._(
    this._database,
    this.scope,
    this._key,
    this.isRevisionStore,
  );
  final bool isRevisionStore;
  static final _openStores = <(sqlite.DatabaseFactory, String)>{};
  final (sqlite.DatabaseFactory, String) _key;
  bool _closed = false;
  final sqlite.Database _database;
  final String scope;
  static const maxBytes = 16 * 1024 * 1024;
  static const maxBackups = 64;
  // Two full 512-revision archives plus index attempts and bounded
  // additional reviewed checkpoints. Never remove consumed attempts.
  static const maxArchiveAttempts = 2048;
  static const _table = 'sync_artifacts';

  static Future<SqliteSyncStorage> open({
    required sqlite.DatabaseFactory factory,
    required String scope,
    required String databasePath,
  }) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope) ||
        path.basename(databasePath) != 'skolary_sync_probe_v1_$scope.sqlite') {
      throw ArgumentError('Invalid sync storage location');
    }
    return _open(factory: factory, scope: scope, databasePath: databasePath);
  }

  /// Separate immutable-revision journal. Never reuses the legacy or probe
  /// merge-base database; its generic legacy mutators are disabled.
  static Future<SqliteSyncStorage> openRevision({
    required sqlite.DatabaseFactory factory,
    required String scope,
    required String databasePath,
  }) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope) ||
        path.basename(databasePath) != 'skolary_revision_v1_$scope.sqlite') {
      throw ArgumentError('Invalid revision storage location');
    }
    return _open(
      factory: factory,
      scope: scope,
      databasePath: databasePath,
      revision: true,
    );
  }

  /// Gated adapter for a later coordinated rollout. No app shell calls this.
  /// The registered browser account or native school scope determines the
  /// location; the legacy baseline stays in its existing separate store.
  static Future<SqliteSyncStorage> openAccountRevision({
    required String schoolFileName,
    required bool Function() active,
  }) async {
    if (!const bool.fromEnvironment('SKOLARY_REVISION_STORAGE_PREVIEW') ||
        !active()) {
      throw UnsupportedError('Account revision storage is disabled.');
    }
    final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(schoolFileName)
        ?.group(1);
    if (scope == null) throw ArgumentError('Invalid school scope');
    final (factory, registeredPath, _) = await resolveSchoolDatabaseLocation(
      fileName: schoolFileName,
    );
    if (!active() ||
        (kIsWeb && registeredPath != '/private_preview_v1_$schoolFileName')) {
      throw const SyncStorageUnavailable();
    }
    final filename = 'skolary_revision_v1_$scope.sqlite';
    final databasePath = kIsWeb
        ? '/$filename'
        : path.join(path.dirname(registeredPath), filename);
    final store = await openRevision(
      factory: factory,
      scope: scope,
      databasePath: databasePath,
    );
    if (!active()) {
      await store.close();
      throw const SyncStorageUnavailable();
    }
    return store;
  }

  /// Inspect only an existing account journal; a missing file is not opened
  /// or created. Any artifact conservatively locks out legacy sync. Corrupt
  /// or inaccessible storage is an explicit unavailable result, never legacy.
  static Future<RevisionStartupStorage> inspectRevisionLocation({
    required sqlite.DatabaseFactory factory,
    required String scope,
    required String databasePath,
  }) async {
    final key = (factory, databasePath);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(scope) ||
        path.basename(databasePath) != 'skolary_revision_v1_$scope.sqlite' ||
        !_openStores.add(key)) {
      return RevisionStartupStorage.unavailable;
    }
    sqlite.Database? database;
    try {
      if (!await factory.databaseExists(databasePath)) {
        return RevisionStartupStorage.unselected;
      }
      database = await factory.openDatabase(
        databasePath,
        options: sqlite.OpenDatabaseOptions(
          readOnly: true,
          // Web VFS requires single-instance persistent databases.
          singleInstance: kIsWeb,
        ),
      );
      final count = await database.rawQuery(
        'SELECT COUNT(*) AS n FROM sync_artifacts',
      );
      final result = (count.single['n'] as int) == 0
          ? RevisionStartupStorage.unselected
          : RevisionStartupStorage.locked;
      await database.close();
      database = null;
      return result;
    } catch (_) {
      try {
        await database?.close();
      } catch (_) {}
      return RevisionStartupStorage.unavailable;
    } finally {
      _openStores.remove(key);
    }
  }

  static Future<RevisionStartupStorage> inspectAccountRevision({
    required String schoolFileName,
  }) async {
    try {
      final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
          .firstMatch(schoolFileName)
          ?.group(1);
      if (scope == null) return RevisionStartupStorage.unavailable;
      final (factory, registeredPath, _) = await resolveSchoolDatabaseLocation(
        fileName: schoolFileName,
      );
      if (kIsWeb && registeredPath != '/private_preview_v1_$schoolFileName') {
        return RevisionStartupStorage.unavailable;
      }
      final filename = 'skolary_revision_v1_$scope.sqlite';
      return await inspectRevisionLocation(
        factory: factory,
        scope: scope,
        databasePath: kIsWeb
            ? '/$filename'
            : path.join(path.dirname(registeredPath), filename),
      );
    } catch (_) {
      return RevisionStartupStorage.unavailable;
    }
  }

  /// Durable local routing decision before the owned revision preview is
  /// handed to a shell. There is deliberately no method to clear this marker.
  Future<void> recordCutoverIntent(String scope) async {
    _requireScope(scope);
    _requireRevision();
    const raw = 'skolary-revision-cutover-v1';
    await _database.transaction((txn) async {
      final existing = await _read(txn, 'cutover_intent');
      if (existing == raw) return;
      if (existing != null) throw const SyncStorageUnavailable();
      await txn.insert(_table, {
        'artifact': 'cutover_intent',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(utf8.encode(raw)).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, 'cutover_intent') != raw) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'cutover_intent') != raw) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Real workspace storage only after the account-scoped browser registration.
  static Future<SqliteSyncStorage> openPrivate(String schoolFileName) async {
    if (!kIsWeb ||
        !const bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') ||
        !const bool.fromEnvironment('SKOLARY_WEB_MANUAL_SYNC_REVIEW')) {
      throw UnsupportedError('Private sync baseline unavailable.');
    }
    final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(schoolFileName)
        ?.group(1);
    if (scope == null) throw ArgumentError('Invalid school scope');
    final (factory, registeredPath, _) = await resolveSchoolDatabaseLocation(
      fileName: schoolFileName,
    );
    if (registeredPath != '/private_preview_v1_$schoolFileName') {
      throw StateError('Private school registration required.');
    }
    return _open(
      factory: factory,
      scope: scope,
      databasePath: '/skolary_private_sync_v1_$scope.sqlite',
    );
  }

  static Future<SqliteSyncStorage> _open({
    required sqlite.DatabaseFactory factory,
    required String scope,
    required String databasePath,
    bool revision = false,
  }) async {
    final key = (factory, databasePath);
    if (!_openStores.add(key)) {
      throw const SyncStorageUnavailable();
    }
    try {
      final db = await factory.openDatabase(
        databasePath,
        options: sqlite.OpenDatabaseOptions(
          version: 1,
          singleInstance: true,
          onCreate: (db, version) async {
            await db.execute(
              'CREATE TABLE sync_artifacts (artifact TEXT PRIMARY KEY NOT NULL, scope TEXT NOT NULL, payload TEXT NOT NULL, digest TEXT NOT NULL)',
            );
          },
        ),
      );
      return SqliteSyncStorage._(db, scope, key, revision);
    } catch (_) {
      _openStores.remove(key);
      rethrow;
    }
  }

  void _requireScope(String expected) {
    if (_closed) throw const SyncStorageUnavailable();
    if (expected != scope) throw ArgumentError('Invalid sync scope');
  }

  void _requireRevision() {
    if (!isRevisionStore) throw const SyncStorageUnavailable();
  }

  void _requireLegacy() {
    if (isRevisionStore) throw const SyncStorageUnavailable();
  }

  String _decode(List<int> bytes) {
    if (bytes.isEmpty ||
        bytes.length > maxBytes ||
        bytes.any((b) => b < 0 || b > 255)) {
      throw const SyncStorageUnavailable();
    }
    return utf8.decode(bytes, allowMalformed: false);
  }

  String _verify(Map<String, Object?> row) {
    final text = row['payload'];
    final digest = row['digest'];
    if (row['scope'] != scope || text is! String || digest is! String) {
      throw const SyncStorageUnavailable();
    }
    final bytes = utf8.encode(text);
    if (bytes.isEmpty ||
        bytes.length > maxBytes ||
        sha256.convert(bytes).toString() != digest) {
      throw const SyncStorageUnavailable();
    }
    return text;
  }

  Future<String?> _read(sqlite.DatabaseExecutor executor, String key) async {
    final rows = await executor.query(
      _table,
      where: 'artifact = ?',
      whereArgs: [key],
    );
    if (rows.isEmpty) return null;
    if (rows.length != 1) throw const SyncStorageUnavailable();
    return _verify(rows.single);
  }

  Future<void> _write(
    String key,
    List<int> bytes, {
    required bool replace,
  }) async {
    final payload = _decode(bytes);
    final digest = sha256.convert(bytes).toString();
    await _database.transaction((txn) async {
      if (!replace &&
          (key == 'pending' || key == 'base') &&
          await _read(txn, key) != null) {
        throw const SyncStorageUnavailable();
      }
      if (!replace && key == 'base' && await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      if (!replace && key != 'pending' && key != 'base') {
        final count = await txn.rawQuery(
          "SELECT COUNT(*) AS n FROM sync_artifacts WHERE artifact NOT IN ('base','pending','migration','migration_freeze','freeze_witness_attempt','cutover_intent','initial_legacy_attempt') AND artifact NOT GLOB 'archive_*' AND artifact NOT GLOB 'epoch_*' AND artifact NOT IN ('browser_pending_local','browser_pending_cloud','browser_previous_local','browser_previous_cloud','browser_previous_receive')",
        );
        if ((count.single['n'] as int) >= maxBackups) {
          throw const SyncStorageUnavailable();
        }
      }
      await txn.insert(
        _table,
        {'artifact': key, 'scope': scope, 'payload': payload, 'digest': digest},
        conflictAlgorithm: replace
            ? sqlite.ConflictAlgorithm.replace
            : sqlite.ConflictAlgorithm.abort,
      );
      if (await _read(txn, key) != payload) {
        throw const SyncStorageUnavailable();
      }
    });
    // Confirm committed read, not only the uncommitted transaction.
    if (await _read(_database, key) != payload) {
      throw const SyncStorageUnavailable();
    }
  }

  @override
  Future<String?> readBase(String scope) async {
    _requireScope(scope);
    return _read(_database, 'base');
  }

  @override
  Future<void> writeBase(String scope, List<int> bytes) async {
    _requireScope(scope);
    _requireLegacy();
    await _write('base', bytes, replace: true);
  }

  @override
  Future<void> prepareInitialBase(String scope, List<int> bytes) async {
    _requireScope(scope);
    _requireLegacy();
    await _write('base', bytes, replace: false);
  }

  static const _freezeMarker = 'skolary-migration-freeze-v1';

  /// A confirmed legacy/manifest drift is sticky across restart. No
  /// automatic unfreeze or deletion is defined by this protocol version.
  Future<bool> migrationFrozen(String scope) async {
    _requireScope(scope);
    _requireRevision();
    final marker = await _read(_database, 'migration_freeze');
    if (marker == null) return false;
    if (marker != _freezeMarker) throw const SyncStorageUnavailable();
    return true;
  }

  Future<void> recordMigrationFreeze(String scope) async {
    _requireScope(scope);
    _requireRevision();
    final bytes = utf8.encode(_freezeMarker);
    await _database.transaction((txn) async {
      final current = await _read(txn, 'migration_freeze');
      if (current == _freezeMarker) return;
      if (current != null ||
          await _read(txn, 'migration') == null ||
          await _read(txn, 'base') == null) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': 'migration_freeze',
        'scope': scope,
        'payload': _freezeMarker,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
    });
    if (!await migrationFrozen(scope)) throw const SyncStorageUnavailable();
  }

  /// Durable receipt before publishing the shared freeze witness.
  /// An unconfirmed attempt is never replayed by this local journal.
  Future<bool> claimFreezeWitnessAttempt(String scope) async {
    _requireScope(scope);
    _requireRevision();
    const raw = 'skolary-freeze-witness-attempt-v1';
    return _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != _freezeMarker) {
        throw const SyncStorageUnavailable();
      }
      final existing = await _read(txn, 'freeze_witness_attempt');
      if (existing == raw) return false;
      if (existing != null) throw const SyncStorageUnavailable();
      await txn.insert(_table, {
        'artifact': 'freeze_witness_attempt',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(utf8.encode(raw)).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, 'freeze_witness_attempt') != raw) {
        throw const SyncStorageUnavailable();
      }
      return true;
    });
  }

  /// Read one consistent journal snapshot without mutating any artifact.
  /// Unknown keys, foreign scope, invalid digests and excessive history
  /// fail closed; callers must still validate lineage and receipts against
  /// remote history and recheck this snapshot before mutation.
  Future<
    ({
      String? base,
      String? pending,
      bool frozen,
      Map<String, String> artifacts,
    })
  >
  readEpochState(String scope) async {
    _requireScope(scope);
    _requireRevision();
    return _database.transaction((txn) async {
      final rows = await txn.query(
        _table,
        columns: ['artifact'],
        where: "artifact GLOB 'epoch_*'",
        limit: 129,
      );
      if (rows.length > 128) throw const SyncStorageUnavailable();
      final artifacts = <String, String>{};
      final keyPattern = RegExp(
        r'^epoch_(adopt|observed|blocked|seal|root)_([a-f0-9]{64})$',
      );
      var bytes = 0;
      for (final row in rows) {
        final key = row['artifact'];
        if (key is! String ||
            !keyPattern.hasMatch(key) ||
            artifacts.containsKey(key)) {
          throw const SyncStorageUnavailable();
        }
        final raw = await _read(txn, key);
        if (raw == null) throw const SyncStorageUnavailable();
        bytes += utf8.encode(raw).length;
        if (bytes > maxBytes) throw const SyncStorageUnavailable();
        artifacts[key] = raw;
      }
      final freeze = await _read(txn, 'migration_freeze');
      if (freeze != null && freeze != _freezeMarker) {
        throw const SyncStorageUnavailable();
      }
      return (
        base: await _read(txn, 'base'),
        pending: await _read(txn, 'pending'),
        frozen: freeze != null,
        artifacts: Map<String, String>.unmodifiable(artifacts),
      );
    });
  }

  /// Durable evidence that an epoch has been sealed or a successor blocked.
  /// These markers are independent of pending writes and never cleared here.
  Future<String?> readEpochFence(
    String scope,
    String predecessor,
    String kind,
  ) async {
    _requireScope(scope);
    _requireRevision();
    return _read(_database, _epochFenceKey(predecessor, kind));
  }

  String _epochFenceKey(String predecessor, String kind) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(predecessor) ||
        !const {'observed', 'blocked'}.contains(kind)) {
      throw ArgumentError('Invalid epoch fence.');
    }
    return 'epoch_${kind}_$predecessor';
  }

  Future<void> recordEpochFence(
    String scope,
    String predecessor,
    String kind,
    String sealId,
  ) async {
    _requireScope(scope);
    _requireRevision();
    final key = _epochFenceKey(predecessor, kind);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(sealId)) {
      throw ArgumentError('Invalid seal ID.');
    }
    final raw = 'skolary-epoch-fence-v1:$kind:$sealId';
    await _database.transaction((txn) async {
      final current = await _read(txn, key);
      if (current == raw) return;
      if (current != null) throw const SyncStorageUnavailable();
      final count = await txn.rawQuery(
        "SELECT COUNT(*) AS n FROM sync_artifacts WHERE artifact GLOB 'epoch_*'",
      );
      if ((count.single['n'] as int) >= 128) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': key,
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(utf8.encode(raw)).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, key) != raw) throw const SyncStorageUnavailable();
    });
    if (await _read(_database, key) != raw) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Atomically preserve the old lineage and move a clean replica to a
  /// separately verified successor. This does not import any school tables.
  Future<void> adoptEpochLineage(
    String scope, {
    required String predecessor,
    required String sealId,
    required String expectedBase,
    required List<int> nextBase,
    bool receiveOnly = false,
    List<int>? carryIntent,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (!hash.hasMatch(predecessor) || !hash.hasMatch(sealId)) {
      throw ArgumentError('Invalid epoch adoption.');
    }
    final next = _decode(nextBase);
    final pending = carryIntent == null ? null : _decode(carryIntent);
    if (receiveOnly && pending != null) {
      throw ArgumentError('Ambiguous epoch adoption.');
    }
    final key = 'epoch_adopt_$predecessor';
    final receipt = jsonEncode({
      'format': pending != null
          ? 'skolary-epoch-carry-adoption-v1'
          : receiveOnly
          ? 'skolary-epoch-receive-adoption-v1'
          : 'skolary-epoch-adoption-v1',
      'seal': sealId,
      'oldBase': expectedBase,
      'newBase': next,
    });
    _decode(utf8.encode(receipt));
    await _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null ||
          await _read(txn, key) != null) {
        throw const SyncStorageUnavailable();
      }
      final count = await txn.rawQuery(
        "SELECT COUNT(*) AS n FROM sync_artifacts WHERE artifact GLOB 'epoch_*'",
      );
      if ((count.single['n'] as int) >= 128) {
        throw const SyncStorageUnavailable();
      }
      for (final (artifact, payload) in [
        (key, receipt),
        ('base', next),
        if (pending != null) ('pending', pending),
      ]) {
        await txn.insert(
          _table,
          {
            'artifact': artifact,
            'scope': scope,
            'payload': payload,
            'digest': sha256.convert(utf8.encode(payload)).toString(),
          },
          conflictAlgorithm: artifact == 'base'
              ? sqlite.ConflictAlgorithm.replace
              : sqlite.ConflictAlgorithm.abort,
        );
        if (await _read(txn, artifact) != payload) {
          throw const SyncStorageUnavailable();
        }
      }
    });
    if (await _read(_database, key) != receipt ||
        await _read(_database, 'base') != next ||
        await _read(_database, 'pending') != pending) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Atomically bridge two already sealed transitions. No intermediate
  /// snapshot is claimed as applied, and the final intent precedes dispatch.
  Future<void> adoptEpochBridge(
    String scope, {
    required String firstRoot,
    required String firstSeal,
    required String secondRoot,
    required String secondSeal,
    required String expectedBase,
    required Map<String, String> expectedArtifacts,
    required List<int> intermediateBase,
    required List<int> finalBase,
    required List<int> carryIntent,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (![firstRoot, firstSeal, secondRoot, secondSeal].every(hash.hasMatch) ||
        firstRoot == secondRoot ||
        firstSeal == secondSeal) {
      throw ArgumentError('Invalid bridge adoption.');
    }
    final middle = _decode(intermediateBase);
    final next = _decode(finalBase);
    final pending = _decode(carryIntent);
    final firstKey = 'epoch_adopt_$firstRoot',
        secondKey = 'epoch_adopt_$secondRoot';
    String receipt(String format, String seal, String old, String entry) =>
        _decode(
          utf8.encode(
            jsonEncode({
              'format': format,
              'seal': seal,
              'oldBase': old,
              'newBase': entry,
            }),
          ),
        );
    final writes = {
      firstKey: receipt(
        'skolary-epoch-bridge-adoption-v1',
        firstSeal,
        expectedBase,
        middle,
      ),
      secondKey: receipt(
        'skolary-epoch-multicarry-adoption-v1',
        secondSeal,
        middle,
        next,
      ),
      'base': next,
      'pending': pending,
    };
    await _database.transaction((txn) async {
      final rows = await txn.query(
        _table,
        columns: ['artifact'],
        where: "artifact GLOB 'epoch_*'",
        limit: 129,
      );
      if (rows.length != expectedArtifacts.length ||
          rows.length > 126 ||
          expectedArtifacts.containsKey(firstKey) ||
          expectedArtifacts.containsKey(secondKey) ||
          expectedArtifacts.keys.any(
            (key) => key.startsWith('epoch_blocked_'),
          ) ||
          await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null ||
          expectedArtifacts['epoch_observed_$firstRoot'] !=
              'skolary-epoch-fence-v1:observed:$firstSeal' ||
          expectedArtifacts['epoch_observed_$secondRoot'] !=
              'skolary-epoch-fence-v1:observed:$secondSeal') {
        throw const SyncStorageUnavailable();
      }
      for (final row in rows) {
        final key = row['artifact'] as String;
        if (!expectedArtifacts.containsKey(key) ||
            await _read(txn, key) != expectedArtifacts[key]) {
          throw const SyncStorageUnavailable();
        }
      }
      for (final entry in writes.entries) {
        await txn.insert(
          _table,
          {
            'artifact': entry.key,
            'scope': scope,
            'payload': entry.value,
            'digest': sha256.convert(utf8.encode(entry.value)).toString(),
          },
          conflictAlgorithm: entry.key == 'base'
              ? sqlite.ConflictAlgorithm.replace
              : sqlite.ConflictAlgorithm.abort,
        );
        if (await _read(txn, entry.key) != entry.value) {
          throw const SyncStorageUnavailable();
        }
      }
    });
    for (final entry in writes.entries) {
      if (await _read(_database, entry.key) != entry.value) {
        throw const SyncStorageUnavailable();
      }
    }
  }

  Future<String?> readEpochAdoption(String scope, String predecessor) async {
    _requireScope(scope);
    _requireRevision();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(predecessor)) {
      throw ArgumentError('Invalid predecessor.');
    }
    return _read(_database, 'epoch_adopt_$predecessor');
  }

  Future<bool> hasEpochSealAttempt(String scope, String predecessor) async {
    _requireScope(scope);
    _requireRevision();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(predecessor)) {
      throw ArgumentError('Invalid predecessor.');
    }
    return await _read(_database, 'epoch_seal_$predecessor') != null;
  }

  /// Durable one-shot epoch publication receipt, bound to the exact old
  /// base and fixed predecessor slot. Does not advance or erase lineage.
  Future<bool> claimEpochAttempt(
    String scope,
    String phase,
    String predecessor,
    String sealId, {
    required String expectedBase,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (!const {'seal', 'root'}.contains(phase) ||
        !hash.hasMatch(predecessor) ||
        !hash.hasMatch(sealId)) {
      throw ArgumentError('Invalid epoch receipt.');
    }
    final key = 'epoch_${phase}_$predecessor';
    final raw = 'skolary-epoch-attempt-v1:$phase:$sealId';
    return _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      final existing = await _read(txn, key);
      if (existing == raw) return false;
      if (existing != null) throw const SyncStorageUnavailable();
      final sealReceipt = await _read(txn, 'epoch_seal_$predecessor');
      if (phase == 'root' &&
          sealReceipt != null &&
          sealReceipt != 'skolary-epoch-attempt-v1:seal:$sealId') {
        throw const SyncStorageUnavailable();
      }
      final count = await txn.rawQuery(
        "SELECT COUNT(*) AS n FROM sync_artifacts WHERE artifact GLOB 'epoch_*'",
      );
      if ((count.single['n'] as int) >= 128) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': key,
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(utf8.encode(raw)).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, key) != raw) throw const SyncStorageUnavailable();
      return true;
    });
  }

  /// Durable write-attempt receipt for a content-addressed archive artifact.
  /// It is never removed or interpreted as proof of successful upload.
  /// Read-only capacity/uncertainty preflight before the first archive PUT.
  /// The individual durable claims remain authoritative at dispatch time.
  Future<bool> canClaimArchiveAttempts(
    String scope,
    Set<String> revisions,
    String index, {
    required String? expectedBase,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (revisions.length > 512 ||
        !hash.hasMatch(index) ||
        !revisions.every(hash.hasMatch)) {
      throw ArgumentError('Invalid archive preflight.');
    }
    final keys = {
      for (final id in revisions) 'archive_revision_$id',
      'archive_index_$index',
    };
    return _database.transaction((txn) async {
      if (expectedBase == null ||
          await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null) {
        return false;
      }
      final rows = await txn.query(
        _table,
        columns: ['artifact'],
        where: "artifact GLOB 'archive_*'",
        limit: maxArchiveAttempts + 1,
      );
      if (rows.length + keys.length > maxArchiveAttempts) return false;
      return !rows.any((row) => keys.contains(row['artifact']));
    });
  }

  Future<bool> claimArchiveAttempt(
    String scope,
    String kind,
    String id, {
    required String? expectedBase,
  }) async {
    _requireScope(scope);
    _requireRevision();
    if (!const {'revision', 'index'}.contains(kind) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw ArgumentError('Invalid archive artifact.');
    }
    final key = 'archive_${kind}_$id';
    final raw = 'skolary-archive-attempt-v1:$kind:$id';
    return _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          expectedBase == null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      final existing = await _read(txn, key);
      if (existing == raw) return false;
      if (existing != null) throw const SyncStorageUnavailable();
      final count = await txn.rawQuery(
        "SELECT COUNT(*) AS n FROM sync_artifacts WHERE artifact GLOB 'archive_*'",
      );
      if ((count.single['n'] as int) >= maxArchiveAttempts) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': key,
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(utf8.encode(raw)).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, key) != raw) throw const SyncStorageUnavailable();
      return true;
    });
  }

  /// Durable one-shot claim for an explicitly reviewed initial legacy upload.
  /// The receipt is retained after read-back; no delete or replay API exists.
  Future<String?> readInitialLegacyAttempt(String scope) async {
    _requireScope(scope);
    _requireRevision();
    return _read(_database, 'initial_legacy_attempt');
  }

  Future<void> claimInitialLegacyAttempt(String scope, List<int> bytes) async {
    _requireScope(scope);
    _requireRevision();
    final raw = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'cutover_intent') != 'skolary-revision-cutover-v1' ||
          await _read(txn, 'initial_legacy_attempt') != null ||
          await _read(txn, 'migration') != null ||
          await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != null ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': 'initial_legacy_attempt',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, 'initial_legacy_attempt') != raw) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await readInitialLegacyAttempt(scope) != raw) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Reserve the shared migration journal for a new-account genesis. The
  /// legacy initialization receipt and genesis claim are mutually exclusive.
  /// Only the synthetic publisher uses this new method in this release.
  Future<void> claimGenesisJournal(String scope, List<int> bytes) async {
    _requireScope(scope);
    _requireRevision();
    final raw = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'cutover_intent') != 'skolary-revision-cutover-v1' ||
          await _read(txn, 'initial_legacy_attempt') != null ||
          await _read(txn, 'migration') != null ||
          await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != null ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': 'migration',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, 'migration') != raw) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await readMigrationJournal(scope) != raw) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Durable migration intent, physically separate from the replica lineage.
  /// Compare-and-swap prevents two local publishers advancing one journal.
  Future<String?> readMigrationJournal(String scope) async {
    _requireScope(scope);
    _requireRevision();
    return _read(_database, 'migration');
  }

  Future<void> advanceMigrationJournal(
    String scope, {
    required String? expected,
    required List<int> bytes,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final raw = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'migration') != expected ||
          await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != null ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': 'migration',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      if (await _read(txn, 'migration') != raw) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'migration') != raw) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Atomically establish a reviewed migration lineage and seal the journal.
  /// A null expected journal is allowed only for a fresh device adoption.
  /// No data-table import is performed.
  Future<void> completeMigrationJournal(
    String scope, {
    required String? expected,
    required List<int> journalBytes,
    required List<int> baseBytes,
    bool requireFreshGenesis = false,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final journal = _decode(journalBytes), base = _decode(baseBytes);
    await _database.transaction((txn) async {
      if (requireFreshGenesis &&
          (expected != null ||
              await _read(txn, 'cutover_intent') !=
                  'skolary-revision-cutover-v1' ||
              await _read(txn, 'initial_legacy_attempt') != null)) {
        throw const SyncStorageUnavailable();
      }
      if (await _read(txn, 'migration') != expected ||
          await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != null ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      for (final (key, payload, bytes) in [
        ('migration', journal, journalBytes),
        ('base', base, baseBytes),
      ]) {
        await txn.insert(_table, {
          'artifact': key,
          'scope': scope,
          'payload': payload,
          'digest': sha256.convert(bytes).toString(),
        }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
        if (await _read(txn, key) != payload) {
          throw const SyncStorageUnavailable();
        }
      }
    });
    if (await _read(_database, 'migration') != journal ||
        await _read(_database, 'base') != base) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Revision-probe journal and state transition: compare the previous
  /// state and require absence of an intent in the same SQL transaction.
  Future<void> prepareRevisionIntent(
    String scope, {
    required String? expectedBase,
    required List<int> bytes,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final raw = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': 'pending',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, 'pending') != raw) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'pending') != raw) {
      throw const SyncStorageUnavailable();
    }
  }

  /// One explicit recovery attempt per immutable revision. The claim is
  /// committed before dispatch and survives completion, restart and epoch
  /// rotation. A crash before dispatch consumes it; never auto-replay.
  Future<String?> readRevisionRetry(String scope, String revisionId) async {
    _requireScope(scope);
    _requireRevision();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(revisionId)) {
      throw ArgumentError('Invalid recovery revision.');
    }
    final raw = await _read(_database, 'revision_retry_$revisionId');
    if (raw != null &&
        !RegExp(r'^skolary-revision-retry-v1:[a-f0-9]{64}:[a-f0-9]{64}$')
            .hasMatch(raw)) {
      throw const SyncStorageUnavailable();
    }
    return raw;
  }

  Future<bool> claimRevisionRetry(
    String scope, {
    required String revisionId,
    required String ticket,
    required String? expectedBase,
    required String expectedPending,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (!hash.hasMatch(revisionId) || !hash.hasMatch(ticket)) {
      throw ArgumentError('Invalid recovery claim.');
    }
    final key = 'revision_retry_$revisionId';
    final digest = sha256.convert(utf8.encode(expectedPending)).toString();
    final raw = 'skolary-revision-retry-v1:$ticket:$digest';
    final claimed = await _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != expectedPending ||
          await _read(txn, key) != null) {
        return false;
      }
      final count = await txn.rawQuery(
        "SELECT COUNT(*) AS n FROM sync_artifacts WHERE artifact GLOB 'revision_retry_*'",
      );
      if ((count.single['n'] as int) >= 1536) return false;
      await txn.insert(_table, {
        'artifact': key,
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(utf8.encode(raw)).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, key) != raw) throw const SyncStorageUnavailable();
      return true;
    });
    if (claimed && await readRevisionRetry(scope, revisionId) != raw) {
      throw const SyncStorageUnavailable();
    }
    return claimed;
  }

  /// Confirm the exact journal and advance lineage atomically; there is
  /// no crash window between clearing the intent and writing the new base.
  Future<void> completeRevisionIntent(
    String scope, {
    required String? expectedBase,
    required String expectedPending,
    required List<int> bytes,
  }) async {
    _requireScope(scope);
    _requireRevision();
    final raw = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != expectedPending) {
        throw const SyncStorageUnavailable();
      }
      await txn.insert(_table, {
        'artifact': 'base',
        'scope': scope,
        'payload': raw,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      await txn.delete(_table, where: 'artifact = ?', whereArgs: ['pending']);
      if (await _read(txn, 'base') != raw ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'base') != raw ||
        await _read(_database, 'pending') != null) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Compare and replace only the exact previously observed lineage.
  Future<void> replaceConfirmedBase(
    String scope, {
    required String? expected,
    required List<int> bytes,
    bool preserveReceiveAncestor = false,
  }) {
    _requireLegacy();
    return _replaceBase(
      scope,
      expected: expected,
      bytes: bytes,
      preserveReceiveAncestor: preserveReceiveAncestor,
    );
  }

  /// Last replaced verified receive ancestor. The current base remains
  /// durable until this slot and its successor are committed together.
  Future<String?> readBrowserReceiveRecovery(String scope) async {
    _requireScope(scope);
    _requireLegacy();
    return _read(_database, 'browser_previous_receive');
  }

  Future<void> replaceRevisionBase(
    String scope, {
    required String? expected,
    required List<int> bytes,
  }) {
    _requireRevision();
    return _replaceBase(scope, expected: expected, bytes: bytes);
  }

  Future<void> _replaceBase(
    String scope, {
    required String? expected,
    required List<int> bytes,
    bool preserveReceiveAncestor = false,
  }) async {
    _requireScope(scope);
    final payload = _decode(bytes);
    final digest = sha256.convert(bytes).toString();
    await _database.transaction((txn) async {
      if (await _read(txn, 'migration_freeze') != null ||
          await _read(txn, 'base') != expected ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
      if (preserveReceiveAncestor) {
        if (expected == null || expected == payload) {
          throw const SyncStorageUnavailable();
        }
        await _putBrowserRecovery(
          txn,
          'browser_previous_receive',
          expected,
          replace: true,
        );
      }
      await txn.insert(_table, {
        'artifact': 'base',
        'scope': scope,
        'payload': payload,
        'digest': digest,
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      if (await _read(txn, 'base') != payload) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'base') != payload) {
      throw const SyncStorageUnavailable();
    }
  }

  @override
  Future<String> writeBackup(
    String scope,
    String prefix,
    List<int> bytes,
  ) async {
    _requireScope(scope);
    if (!RegExp(r'^[a-z_]{1,48}$').hasMatch(prefix)) {
      throw ArgumentError('Invalid backup prefix');
    }
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final key = '${prefix}_$nonce';
    await _write(key, bytes, replace: false);
    return 'browser-sync:$scope:$key';
  }

  Future<String?> readBackup(String scope, String reference) async {
    _requireScope(scope);
    final prefix = 'browser-sync:$scope:';
    if (!reference.startsWith(prefix)) {
      throw ArgumentError('Invalid backup reference');
    }
    final key = reference.substring(prefix.length);
    if (!RegExp(r'^[a-z_]{1,48}_[a-f0-9]{32}$').hasMatch(key)) {
      throw ArgumentError('Invalid backup reference');
    }
    return _read(_database, key);
  }

  @override
  Future<String?> readPendingWrite(String scope) async {
    _requireScope(scope);
    return _read(_database, 'pending');
  }

  Future<void> _putBrowserRecovery(
    sqlite.DatabaseExecutor txn,
    String key,
    String payload, {
    required bool replace,
  }) async {
    final bytes = utf8.encode(payload);
    _decode(bytes);
    await txn.insert(
      _table,
      {
        'artifact': key,
        'scope': scope,
        'payload': payload,
        'digest': sha256.convert(bytes).toString(),
      },
      conflictAlgorithm: replace
          ? sqlite.ConflictAlgorithm.replace
          : sqlite.ConflictAlgorithm.abort,
    );
    if (await _read(txn, key) != payload) throw const SyncStorageUnavailable();
  }

  /// Last confirmed write recovery, distinct from immutable/manual backups.
  Future<({String? local, String? cloud})> readBrowserWriteRecovery(
    String scope,
  ) async {
    _requireScope(scope);
    _requireLegacy();
    return _database.transaction(
      (txn) async => (
        local: await _read(txn, 'browser_previous_local'),
        cloud: await _read(txn, 'browser_previous_cloud'),
      ),
    );
  }

  Future<({String local, String cloud})> readPendingBrowserRecovery(
    String scope,
    String expected,
  ) async {
    _requireScope(scope);
    _requireLegacy();
    return _database.transaction((txn) async {
      if (await _read(txn, 'pending') != expected) {
        throw const SyncStorageUnavailable();
      }
      final local = await _read(txn, 'browser_pending_local');
      final cloud = await _read(txn, 'browser_pending_cloud');
      if (local == null || cloud == null) throw const SyncStorageUnavailable();
      return (local: local, cloud: cloud);
    });
  }

  /// Atomically bind a browser write to its exact verified ancestor and
  /// original snapshots. The last confirmed recovery pair is untouched
  /// until this intent is conclusively confirmed.
  Future<void> prepareBrowserWrite(
    String scope, {
    required String? expectedBase,
    required List<int> bytes,
    required String localRecovery,
    required String cloudRecovery,
  }) async {
    _requireScope(scope);
    _requireLegacy();
    final payload = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != null ||
          await _read(txn, 'browser_pending_local') != null ||
          await _read(txn, 'browser_pending_cloud') != null) {
        throw const SyncStorageUnavailable();
      }
      await _putBrowserRecovery(
        txn,
        'browser_pending_local',
        localRecovery,
        replace: false,
      );
      await _putBrowserRecovery(
        txn,
        'browser_pending_cloud',
        cloudRecovery,
        replace: false,
      );
      await txn.insert(_table, {
        'artifact': 'pending',
        'scope': scope,
        'payload': payload,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.abort);
      if (await _read(txn, 'pending') != payload) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'pending') != payload ||
        await _read(_database, 'browser_pending_local') != localRecovery ||
        await _read(_database, 'browser_pending_cloud') != cloudRecovery) {
      throw const SyncStorageUnavailable();
    }
  }

  /// Cancel only an intent that has not attempted a cloud request.
  Future<void> cancelUnsentBrowserWrite(String scope, String expected) async {
    _requireScope(scope);
    _requireLegacy();
    await _database.transaction((txn) async {
      if (await _read(txn, 'pending') != expected ||
          await _read(txn, 'browser_pending_local') == null ||
          await _read(txn, 'browser_pending_cloud') == null) {
        throw const SyncStorageUnavailable();
      }
      for (final key in [
        'pending',
        'browser_pending_local',
        'browser_pending_cloud',
      ]) {
        await txn.delete(_table, where: 'artifact = ?', whereArgs: [key]);
      }
    });
  }

  /// The service verifies remote bytes and local import before this commit.
  /// A crash cannot leave a new baseline paired with the old pending intent.
  Future<void> confirmBrowserWrite(
    String scope, {
    required String? expectedBase,
    required String expectedPending,
    required List<int> bytes,
  }) async {
    _requireScope(scope);
    _requireLegacy();
    final payload = _decode(bytes);
    await _database.transaction((txn) async {
      if (await _read(txn, 'base') != expectedBase ||
          await _read(txn, 'pending') != expectedPending) {
        throw const SyncStorageUnavailable();
      }
      final localRecovery = await _read(txn, 'browser_pending_local');
      final cloudRecovery = await _read(txn, 'browser_pending_cloud');
      if (localRecovery == null || cloudRecovery == null) {
        throw const SyncStorageUnavailable();
      }
      await _putBrowserRecovery(
        txn,
        'browser_previous_local',
        localRecovery,
        replace: true,
      );
      await _putBrowserRecovery(
        txn,
        'browser_previous_cloud',
        cloudRecovery,
        replace: true,
      );
      await txn.insert(_table, {
        'artifact': 'base',
        'scope': scope,
        'payload': payload,
        'digest': sha256.convert(bytes).toString(),
      }, conflictAlgorithm: sqlite.ConflictAlgorithm.replace);
      for (final key in [
        'pending',
        'browser_pending_local',
        'browser_pending_cloud',
      ]) {
        await txn.delete(_table, where: 'artifact = ?', whereArgs: [key]);
      }
      if (await _read(txn, 'base') != payload ||
          await _read(txn, 'pending') != null) {
        throw const SyncStorageUnavailable();
      }
    });
    if (await _read(_database, 'base') != payload ||
        await _read(_database, 'pending') != null) {
      throw const SyncStorageUnavailable();
    }
  }

  @override
  Future<void> preparePendingWrite(String scope, List<int> bytes) async {
    _requireScope(scope);
    _requireLegacy();
    await _write('pending', bytes, replace: false);
  }

  @override
  Future<void> clearPendingWrite(String scope, String expected) async {
    _requireScope(scope);
    _requireLegacy();
    await _database.transaction((txn) async {
      if (await _read(txn, 'pending') != expected ||
          await _read(txn, 'browser_pending_local') != null ||
          await _read(txn, 'browser_pending_cloud') != null) {
        throw const SyncStorageUnavailable();
      }
      await txn.delete(_table, where: 'artifact = ?', whereArgs: ['pending']);
    });
    if (await _read(_database, 'pending') != null) {
      throw const SyncStorageUnavailable();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _database.close();
    _openStores.remove(_key);
  }
}
