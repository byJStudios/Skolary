import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../school_repository.dart';
import 'graph_client.dart';
import 'pending_write.dart';
import '../../domain/sync/snapshot_merge.dart';
import '../../domain/backup/school_backup_codec.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../core/microsoft_auth.dart';
import '../../core/platform/native_errors.dart';
import '../storage/sync_storage.dart';
import '../storage/sync_storage_unsupported.dart'
    if (dart.library.io) '../storage/sync_storage_native.dart'
    as platform;

enum JStudiosV080SyncStatus {
  unverified,
  checking,
  current,
  localPending,
  cloudPending,
  conflict,
  uploading,
  downloading,
  error,
}

/// Stable presentation outcomes; diagnostic messages remain unchanged.
enum NativeSyncOutcome {
  writeProposed,
  writeUnchanged,
  writeDiverged,
  recoveryChanged,
  recoveryLocalChanged,
  recoveryConfirmed,
  beforeLocalChanged,
  duringLocalCloudChanged,
  mergeRecovered,
  nativeBaseInvalid,
  nativeMatch,
  nativeUploadVerified,
  nativeUploadNewEdits,
  nativeImportOverview,
  nativeImportVerified,
  nativeMergeOverview,
  nativeMergeCloudWaiting,
  nativeMerged,
  nativePreviewChanged,
  nativeOverlapping,
  nativeCloudResolved,
  nativeCloudReplacedPending,
  nativeLocalVerified,
  nativeCloudChanged,
  nativeEditsSaved,
  nativeNextEdits,
  nativeAwaitUpload,
  nativeAwaitDownload,
  nativeConflictUnchanged,
}

enum NativeSyncFailure {
  authorization,
  connection,
  other;

  static NativeSyncFailure classify(Object error) {
    if (error is JStudiosV080GraphUnauthorized) return authorization;
    if (isSyncConnectionFailure(error)) {
      return connection;
    }
    return other;
  }
}

class JStudiosV080SyncResult {
  const JStudiosV080SyncResult({
    required this.status,
    required this.message,
    this.outcome,
    this.failure,
    this.checkedAt,
    this.backupPath,
  });
  final JStudiosV080SyncStatus status;
  final String message;
  final NativeSyncOutcome? outcome;
  final NativeSyncFailure? failure;
  final DateTime? checkedAt;
  final String? backupPath;
}

/// RC2: automatic sync on foreground and saved local changes (coordinator).
/// A divergent first-use state needs an explicit choice. Three-way merging
/// is only permitted with a verified baseline and no per-record collision.
class JStudiosV080SyncService {
  JStudiosV080SyncService({
    required this.user,
    this.repositoryProvider,
    SyncStorage? storage,
  }) : _storage = storage ?? platform.createSyncStorage(),
       _graph = JStudiosV080GraphAppRoot(respectRevisionFence: true),
       _syntheticProbe = false,
       _probeToken = null;

  /// Isolated test entry point, fixed synthetic identity and token. It never
  /// accepts a real account or uses the production authentication adapter.
  JStudiosV080SyncService.syntheticProbe({
    required Future<JStudiosSchoolRepository> Function()
    this.repositoryProvider,
    required this._storage,
    required http.Client client,
  }) : user = syntheticUser,
       _graph = JStudiosV080GraphAppRoot(
         client: client,
         browserSignedUrlsOnly: true,
       ),
       _syntheticProbe = true,
       _probeToken = null;

  /// Real-tenant integration fixture. All logical school identity and
  /// file names remain synthetic and unique to the run.
  JStudiosV080SyncService.tenantProbe({
    required String nonce,
    required this.repositoryProvider,
    required this._storage,
    required http.Client client,
    required Future<String> Function() tokenProvider,
  }) : user = tenantProbeIdentity(nonce),
       _graph = JStudiosV080GraphAppRoot.tenantProbe(
         nonce: nonce,
         client: client,
       ),
       _syntheticProbe = true,
       _probeToken = tokenProvider;

  static MicrosoftUser tenantProbeIdentity(String nonce) {
    JStudiosV080GraphAppRoot.probeFileName(nonce);
    return MicrosoftUser(
      tenantId: 'synthetic-tenant-probe',
      id: 'synthetic-$nonce',
      email: 'synthetic@example.invalid',
      displayName: 'Synthetic tenant probe',
    );
  }

  final Future<String> Function()? _probeToken;

  static const syntheticUser = MicrosoftUser(
    tenantId: 'synthetic-sync-tenant',
    id: 'synthetic-sync-user',
    email: 'synthetic@example.invalid',
    displayName: 'Synthetic sync test',
  );
  final bool _syntheticProbe;

  final SyncStorage _storage;

  final Future<JStudiosSchoolRepository> Function()? repositoryProvider;

  final MicrosoftUser user;
  final MicrosoftAuthService _auth = MicrosoftAuthService();
  final JStudiosV080GraphAppRoot _graph;
  final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  bool _disposed = false;
  bool _syntheticBusy = false;

  void _beginSyntheticOperation() {
    if (!_syntheticProbe) return;
    _ensureActive();
    if (_syntheticBusy) throw StateError('Sync operation already running.');
    _syntheticBusy = true;
  }

  void _endSyntheticOperation() {
    if (_syntheticProbe) _syntheticBusy = false;
  }

  String? _verifiedBase;

  void _ensureActive() {
    if (_disposed) throw StateError('Synchronisation beendet.');
  }

  // Only allow controlled messages. FormatException, HTTP client and socket
  // errors may include signed URLs, tokens, JSON fragments or local paths.
  static String safeErrorMessage(Object error) {
    if (error is JStudiosV080GraphException) return error.message;
    if (error is MicrosoftSessionException) return error.message;
    if (error is TimeoutException) {
      return 'Zeitüberschreitung (N01). Bitte erneut versuchen.';
    }
    if (isSocketFailure(error) || error is http.ClientException) {
      return 'Netzwerkverbindung unterbrochen (N02). Bitte erneut versuchen.';
    }
    if (error is FormatException) {
      return 'Datenformat oder Prüfsumme ungültig (V01). Kein stilles Überschreiben.';
    }
    if (isFileSystemFailure(error) || error is SyncStorageUnavailable) {
      return 'Lokale Datensicherung nicht verfügbar (L01).';
    }
    if (error is StateError) {
      return 'Datenstand oder Sitzung hat sich geändert (L02). Bitte erneut prüfen.';
    }
    return 'Lokaler Abgleich nicht abgeschlossen (L03). Bitte erneut prüfen.';
  }

  String describeError(Object error) {
    if (error is JStudiosV080GraphUnauthorized) _auth.invalidateGraphToken();
    return safeErrorMessage(error);
  }

  Future<JStudiosSchoolRepository> _openRepository() async {
    final provider = repositoryProvider;
    final repository = await (provider != null
        ? provider()
        : JStudiosSchoolRepository.open(
            tenantId: user.tenantId,
            userId: user.id,
          ));
    if (_syntheticProbe &&
        repository.accountScope !=
            JStudiosSchoolRepository.scopedFileName(user.tenantId, user.id)) {
      await repository.close();
      throw StateError('Unexpected synthetic repository account.');
    }
    return repository;
  }

  Future<String> _accessToken() async {
    _ensureActive();
    final probe = _probeToken;
    if (probe != null) return await probe();
    return _syntheticProbe
        ? 'synthetic-probe-token'
        : await _auth.graphAccessTokenFor(user);
  }

  String get _scope =>
      sha256.convert(utf8.encode('${user.tenantId}|${user.id}')).toString();
  String get _baseKey => 'jstudios.v080.sync.$_scope.base';
  String get _timeKey => 'jstudios.v080.sync.$_scope.completedAt';
  static const _deviceKey = 'jstudios.v080.deviceId';

  SyncPendingWriteStorage? get _journal {
    if (!_syntheticProbe) return null;
    final storage = _storage;
    if (storage is SyncPendingWriteStorage) {
      return storage as SyncPendingWriteStorage;
    }
    // Real-tenant synthetic writes must have a durable intent.
    if (_probeToken != null) throw const SyncStorageUnavailable();
    return null;
  }

  Future<String?> _uploadWithIntent({
    required String token,
    required String rootId,
    required JStudiosV080GraphFile? previous,
    required String json,
    String? mergeLocalFingerprint,
  }) async {
    final journal = _journal;
    String? raw;
    if (journal != null) {
      raw = PendingWriteIntent(
        scope: _scope,
        proposed: json,
        mergeLocalFingerprint: mergeLocalFingerprint,
        previousId: previous?.id,
        previousEtag: previous?.etag,
        previousDigest: previous == null
            ? null
            : PendingWriteIntent.digest(previous.content),
      ).toJson();
      await journal.preparePendingWrite(_scope, utf8.encode(raw));
    }
    _ensureActive();
    await _graph.upload(
      token: token,
      rootId: rootId,
      previous: previous,
      json: json,
    );
    return raw;
  }

  PendingWriteObservation _observeIntent(
    String raw,
    JStudiosV080GraphFile? remote,
  ) {
    final intent = PendingWriteIntent.parse(raw, _scope);
    JStudiosV080CloudDocument.parse(
      intent.proposed,
      user.tenantId,
      user.id,
      JStudiosSchoolRepository.syncTables.toSet(),
    );
    return intent.observe(
      id: remote?.id,
      etag: remote?.etag,
      content: remote?.content,
    );
  }

  Future<JStudiosV080SyncResult?> _pendingResult(
    JStudiosV080GraphFile? remote,
  ) async {
    final raw = await _journal?.readPendingWrite(_scope);
    if (raw == null) return null;
    final observed = _observeIntent(raw, remote);
    final detail = switch (observed) {
      PendingWriteObservation.proposedPresent =>
        'Vorgesehene Version vorhanden.',
      PendingWriteObservation.unchanged => 'Vorheriger Stand unveraendert.',
      PendingWriteObservation.diverged => 'Cloud-Stand abweichend.',
    };
    return JStudiosV080SyncResult(
      status: JStudiosV080SyncStatus.conflict,
      message:
          'Offener Schreibvorgang (W01). $detail Kein automatischer Abgleich.',
      outcome: switch (observed) {
        PendingWriteObservation.proposedPresent =>
          NativeSyncOutcome.writeProposed,
        PendingWriteObservation.unchanged => NativeSyncOutcome.writeUnchanged,
        PendingWriteObservation.diverged => NativeSyncOutcome.writeDiverged,
      },
      checkedAt: DateTime.now(),
    );
  }

  void _verifyIntent(String? raw, JStudiosV080GraphFile? remote) {
    if (raw != null &&
        _observeIntent(raw, remote) !=
            PendingWriteObservation.proposedPresent) {
      throw StateError('Schreibvorgang nicht eindeutig verifiziert (W02).');
    }
  }

  Future<void> _finishIntent(String? raw) async {
    if (raw == null) return;
    _ensureActive();
    await _journal!.clearPendingWrite(_scope, raw);
  }

  /// Explicit recovery review. No school table, baseline, journal or cloud
  /// modification. The opaque review is bound to this service instance.
  Future<PendingWriteRecoveryReview?> reviewPendingWrite() async {
    if (!_syntheticProbe || _journal == null) {
      throw StateError('Recovery preview unavailable.');
    }
    _beginSyntheticOperation();
    JStudiosSchoolRepository? repository;
    try {
      final raw = await _journal!.readPendingWrite(_scope);
      if (raw == null) return null;
      repository = await _openRepository();
      return await _reviewPending(repository, raw);
    } finally {
      try {
        await repository?.close();
      } finally {
        _endSyntheticOperation();
      }
    }
  }

  Future<PendingWriteRecoveryReview> _reviewPending(
    JStudiosSchoolRepository repository,
    String raw,
  ) async {
    final intent = PendingWriteIntent.parse(raw, _scope);
    final proposed = JStudiosV080CloudDocument.parse(
      intent.proposed,
      user.tenantId,
      user.id,
      JStudiosSchoolRepository.syncTables.toSet(),
    ).snapshot;
    final before = JStudiosV080Snapshot(
      tables: await repository.exportSyncTables(),
    );
    final token = await _accessToken();
    final remote = (await _graph.read(token, forceFresh: true)).file;
    final after = JStudiosV080Snapshot(
      tables: await repository.exportSyncTables(),
    );
    _ensureActive();
    if (before.fingerprint != after.fingerprint ||
        await _journal!.readPendingWrite(_scope) != raw) {
      throw StateError('Pending write review changed.');
    }
    return PendingWriteRecoveryReview._(
      owner: this,
      raw: raw,
      observed: _observeIntent(raw, remote),
      local: after.fingerprint,
      proposed: proposed.fingerprint,
      mergeLocalFingerprint: intent.mergeLocalFingerprint,
      remoteId: remote?.id,
      remoteEtag: remote?.etag,
      remoteDigest: remote == null
          ? null
          : PendingWriteIntent.digest(remote.content),
    );
  }

  /// Explicitly acknowledge an already-completed write. Never repeats a PUT
  /// or imports school data. Other observations must remain blocked because
  /// the original upload session may still exist, or the two sides diverge.
  Future<JStudiosV080SyncResult> acknowledgePendingWrite(
    PendingWriteRecoveryReview review,
  ) async {
    if (!_syntheticProbe ||
        _journal == null ||
        !identical(review._owner, this) ||
        !review.canAcknowledge) {
      throw StateError('Recovery confirmation unavailable.');
    }
    _beginSyntheticOperation();
    JStudiosSchoolRepository? repository;
    try {
      repository = await _openRepository();
      final current = await _reviewPending(repository, review._raw);
      if (!current.canAcknowledge || !review._matches(current)) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'W03: Datenstand seit Wiederherstellungspruefung geaendert.',
          outcome: NativeSyncOutcome.recoveryChanged,
        );
      }
      final intent = PendingWriteIntent.parse(review._raw, _scope);
      final proposed = JStudiosV080CloudDocument.parse(
        intent.proposed,
        user.tenantId,
        user.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      ).snapshot;
      await _markSuccessful(proposed.fingerprint, proposed);
      // An interruption before clearing the exact intent remains recoverable.
      _ensureActive();
      final now = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (now.fingerprint != proposed.fingerprint) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'W03: Lokale Daten waehrend Wiederherstellung geaendert.',
          outcome: NativeSyncOutcome.recoveryLocalChanged,
        );
      }
      await _finishIntent(review._raw);
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.current,
        message: 'Wiederherstellung bestaetigt. Kein neuer Upload oder Import.',
        outcome: NativeSyncOutcome.recoveryConfirmed,
        checkedAt: DateTime.now(),
      );
    } catch (error) {
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.error,
        message: describeError(error),
        failure: NativeSyncFailure.classify(error),
      );
    } finally {
      try {
        await repository?.close();
      } finally {
        _endSyntheticOperation();
      }
    }
  }

  /// Explicitly complete a previously uploaded merge, only if the exact
  /// original local snapshot survives and the user supplies its independently
  /// encrypted recovery copy. No new cloud write is permitted.
  Future<JStudiosV080SyncResult> recoverPendingMerge(
    PendingWriteRecoveryReview review, {
    required Uint8List rescue,
    required String password,
  }) async {
    if (!_syntheticProbe ||
        _journal == null ||
        !identical(review._owner, this) ||
        !review.canRecoverMerge) {
      throw StateError('Merge recovery unavailable.');
    }
    _beginSyntheticOperation();
    JStudiosSchoolRepository? repository;
    try {
      repository = await _openRepository();
      final recovery = await SchoolBackupCodec().decode(
        bytes: rescue,
        accountScope: repository.accountScope,
        password: password,
        expectedTables: JStudiosSchoolRepository.syncTables.toSet(),
      );
      if (recovery.snapshot.fingerprint != review._local) {
        throw StateError(
          'Recovery copy does not match the reviewed local data.',
        );
      }
      final current = await _reviewPending(repository, review._raw);
      if (!current.canRecoverMerge || !review._matches(current)) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'W03: Datenstand seit Wiederherstellungspruefung geaendert.',
          outcome: NativeSyncOutcome.recoveryChanged,
        );
      }
      final intent = PendingWriteIntent.parse(review._raw, _scope);
      final proposed = JStudiosV080CloudDocument.parse(
        intent.proposed,
        user.tenantId,
        user.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      ).snapshot;
      await repository.validateBackupTables(
        proposed.tables,
        expectedLocalFingerprint: current._local,
      );
      final backup = await _backup(
        recovery.snapshot,
        prefix: 'recover_merge_local',
      );
      final finalReview = await _reviewPending(repository, review._raw);
      if (!finalReview.canRecoverMerge || !review._matches(finalReview)) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'W03: Datenstand vor lokaler Uebernahme geaendert.',
          outcome: NativeSyncOutcome.beforeLocalChanged,
        );
      }
      _ensureActive();
      await repository.importSyncTables(
        proposed.tables,
        expectedLocalFingerprint: current._local,
        notifyChanges: false,
      );
      final imported = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (imported.fingerprint != proposed.fingerprint) {
        throw StateError('Recovered merge was not verified.');
      }
      // A new remote version after the local import does not erase the journal.
      final token = await _accessToken();
      final remote = (await _graph.read(token, forceFresh: true)).file;
      if (_observeIntent(review._raw, remote) !=
              PendingWriteObservation.proposedPresent ||
          remote?.id != review._remoteId ||
          remote?.etag != review._remoteEtag) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'W03: Cloud-Stand waehrend lokaler Uebernahme geaendert.',
          outcome: NativeSyncOutcome.duringLocalCloudChanged,
        );
      }
      await _markSuccessful(proposed.fingerprint, proposed);
      final now = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (now.fingerprint != proposed.fingerprint) {
        throw StateError('Local data changed during recovery.');
      }
      await _finishIntent(review._raw);
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.current,
        message: 'Zusammenfuehrung lokal wiederhergestellt. Kein neuer Upload.',
        outcome: NativeSyncOutcome.mergeRecovered,
        backupPath: backup,
        checkedAt: DateTime.now(),
      );
    } catch (error) {
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.error,
        message: describeError(error),
        failure: NativeSyncFailure.classify(error),
      );
    } finally {
      try {
        await repository?.close();
      } finally {
        _endSyntheticOperation();
      }
    }
  }

  Future<String?> lastConfirmedFingerprint() => _prefs.getString(_baseKey);

  Future<DateTime?> lastSuccessfulSync() async {
    final date = await _prefs.getString(_timeKey);
    return date == null ? null : DateTime.tryParse(date);
  }

  Future<String> _deviceId() async {
    if (_syntheticProbe) return 'synthetic-device-${user.id}';
    final saved = await _prefs.getString(_deviceKey);
    if (saved != null && saved.length >= 16) {
      return saved;
    }
    final random = Random.secure();
    final value = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((n) => n.toRadixString(16).padLeft(2, '0')).join();
    await _prefs.setString(_deviceKey, value);
    return value;
  }

  JStudiosV080SyncStatus _status(JStudiosV080Decision action) =>
      switch (action) {
        JStudiosV080Decision.current => JStudiosV080SyncStatus.current,
        JStudiosV080Decision.upload => JStudiosV080SyncStatus.localPending,
        JStudiosV080Decision.download => JStudiosV080SyncStatus.cloudPending,
        JStudiosV080Decision.conflict => JStudiosV080SyncStatus.conflict,
      };

  String _message(JStudiosV080Decision action) => switch (action) {
    JStudiosV080Decision.current =>
      'Aktuell: Lokaler Stand und OneDrive stimmen überein.',
    JStudiosV080Decision.upload => 'Lokale Änderungen warten auf den Upload.',
    JStudiosV080Decision.download =>
      'Cloud-Änderungen stehen zum Herunterladen bereit.',
    JStudiosV080Decision.conflict =>
      'Konflikt: Beide Datenstände unterscheiden sich. Nichts überschrieben.',
  };

  Future<JStudiosV080SyncResult> run({
    required bool perform,
    bool allowDownload = true,
    bool Function()? mayImport,
    void Function(String)? onPhase,
  }) async {
    _beginSyntheticOperation();
    JStudiosSchoolRepository? repository;
    try {
      _ensureActive();
      onPhase?.call('Lokale Datenbank öffnen …');
      repository = await _openRepository();
      onPhase?.call('Lokale Schuldaten vergleichen …');
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final base = await _prefs.getString(_baseKey);
      onPhase?.call('Microsoft-Sitzung und Zugriffstoken prüfen …');
      final accessToken = await _accessToken();
      final remoteState = await _graph.read(accessToken, onPhase: onPhase);
      onPhase?.call('Lokalen Stand mit OneDrive vergleichen …');
      final remoteFile = remoteState.file;
      final pending = await _pendingResult(remoteFile);
      if (pending != null) return pending;
      final remote = remoteFile == null
          ? null
          : JStudiosV080CloudDocument.parse(
              remoteFile.content,
              user.tenantId,
              user.id,
              JStudiosSchoolRepository.syncTables.toSet(),
            );
      // The browser's preferences and durable store can be evicted separately.
      // Do not trust a cached fingerprint without its verified ancestor.
      if (_syntheticProbe &&
          base != null &&
          await _loadBaseSnapshot(base) == null) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'Bestaetigte Sync-Basis fehlt oder ist beschaedigt. Kein automatischer Abgleich.',
          outcome: NativeSyncOutcome.nativeBaseInvalid,
        );
      }
      if (_syntheticProbe && perform && remote != null) {
        await repository.validateBackupTables(
          remote.snapshot.tables,
          expectedLocalFingerprint: local.fingerprint,
        );
      }
      final choice = JStudiosV080Planner.choose(
        local: local.fingerprint,
        remote: remote?.snapshot.fingerprint,
        base: base,
        localEmpty: local.isEmpty,
      );
      if (perform &&
          allowDownload &&
          (mayImport?.call() ?? true) &&
          choice == JStudiosV080Decision.conflict &&
          remote != null &&
          remoteFile != null) {
        final original = await _loadBaseSnapshot(base);
        final merged = JStudiosV080SafeMerger.tryMerge(
          base: original,
          local: local,
          cloud: remote.snapshot,
        );
        if (merged != null) {
          onPhase?.call(
            'Konfliktfreie Zusammenführung prüfen und übertragen …',
          );
          return await _applyMerged(
            repository: repository,
            token: accessToken,
            rootId: remoteState.rootId,
            previous: remoteFile,
            local: local,
            cloud: remote.snapshot,
            merged: merged,
            mayImport: mayImport,
          );
        }
      }
      if (!perform ||
          choice == JStudiosV080Decision.conflict ||
          ((!allowDownload || !(mayImport?.call() ?? true)) &&
              choice == JStudiosV080Decision.download)) {
        return JStudiosV080SyncResult(
          status: _status(choice),
          message: _message(choice),
          outcome: switch (choice) {
            JStudiosV080Decision.current => NativeSyncOutcome.nativeMatch,
            JStudiosV080Decision.upload => NativeSyncOutcome.nativeAwaitUpload,
            JStudiosV080Decision.download =>
              NativeSyncOutcome.nativeAwaitDownload,
            JStudiosV080Decision.conflict =>
              NativeSyncOutcome.nativeConflictUnchanged,
          },
          checkedAt: DateTime.now(),
        );
      }
      if (choice == JStudiosV080Decision.current) {
        onPhase?.call('Bestätigten Datenstand speichern …');
        await _markSuccessful(local.fingerprint, local);
        return JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.current,
          message: 'Aktuell: Cloud und lokale Schuldaten sind identisch.',
          outcome: NativeSyncOutcome.nativeMatch,
          checkedAt: DateTime.now(),
        );
      }
      if (choice == JStudiosV080Decision.upload) {
        // Re-read the local database immediately before uploading. An edit
        // made since the first inspection must trigger a new sync instead.
        final latest = JStudiosV080Snapshot(
          tables: await repository.exportSyncTables(),
        );
        if (latest.fingerprint != local.fingerprint) {
          throw StateError(
            'Lokale Daten wurden während der Prüfung geändert. Bitte erneut starten.',
          );
        }
        final document = JStudiosV080CloudDocument(
          tenantId: user.tenantId,
          userId: user.id,
          writer: await _deviceId(),
          writtenAt: DateTime.now().toUtc(),
          snapshot: local,
        );
        onPhase?.call('Lokale Änderungen zu OneDrive übertragen …');
        _ensureActive();
        final intent = await _uploadWithIntent(
          token: accessToken,
          rootId: remoteState.rootId,
          previous: remoteFile,
          json: document.toJson(),
        );
        onPhase?.call('Upload in OneDrive verifizieren …');
        final verified = await _graph.read(accessToken);
        _verifyIntent(intent, verified.file);
        if (verified.file == null) {
          throw const JStudiosV080GraphException(
            'Cloud-Datei fehlt nach Upload.',
          );
        }
        final received = JStudiosV080CloudDocument.parse(
          verified.file!.content,
          user.tenantId,
          user.id,
          JStudiosSchoolRepository.syncTables.toSet(),
        );
        if (received.snapshot.fingerprint != local.fingerprint) {
          throw const JStudiosV080GraphException(
            'Upload-Prüfung fehlgeschlagen.',
          );
        }
        await _markSuccessful(local.fingerprint, local);
        await _finishIntent(intent);
        final now = JStudiosV080Snapshot(
          tables: await repository.exportSyncTables(),
        );
        return JStudiosV080SyncResult(
          status: now.fingerprint == local.fingerprint
              ? JStudiosV080SyncStatus.current
              : JStudiosV080SyncStatus.localPending,
          message: now.fingerprint == local.fingerprint
              ? 'Upload erfolgreich geprüft. Schuldaten sind aktuell.'
              : 'Upload erfolgreich. Währenddessen gab es neue lokale Änderungen.',
          outcome: now.fingerprint == local.fingerprint
              ? NativeSyncOutcome.nativeUploadVerified
              : NativeSyncOutcome.nativeUploadNewEdits,
          checkedAt: DateTime.now(),
        );
      }
      // Download only if the local state has not changed while checking.
      if (remote == null || remoteFile == null) {
        throw StateError('Cloud-Inhalt wurde unerwartet entfernt.');
      }
      final latest = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (latest.fingerprint != local.fingerprint) {
        throw StateError(
          'Lokale Schuldaten wurden während des Downloads geändert.',
        );
      }
      // One additional metadata/content check, guarding against a competing
      // upload between the initial decision and the destructive SQL action.
      onPhase?.call('Cloud-Stand erneut vor Import prüfen …');
      final checked = await _graph.read(accessToken);
      if (checked.file == null || checked.file!.etag != remoteFile.etag) {
        throw const JStudiosV080GraphException(
          'Cloud änderte sich während des Downloads.',
        );
      }
      onPhase?.call('Sicherung erstellen und Cloud-Daten lokal übernehmen …');
      final backup = await _backup(local);
      if (!(mayImport?.call() ?? true)) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.cloudPending,
          message: 'Cloud-Änderungen verfügbar. Zur Übersicht wechseln, um sie zu übernehmen.',
          outcome: NativeSyncOutcome.nativeImportOverview,
        );
      }
      _ensureActive();
      await repository.importSyncTables(
        remote.snapshot.tables,
        expectedLocalFingerprint: local.fingerprint,
        notifyChanges: false,
        mayImport: mayImport,
      );
      final imported = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (imported.fingerprint != remote.snapshot.fingerprint) {
        throw StateError(
          'Lokale Prüfung nach Import fehlgeschlagen. Backup aufbewahren!',
        );
      }
      await _markSuccessful(remote.snapshot.fingerprint, remote.snapshot);
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.current,
        message:
            'Cloud-Daten übernommen und verifiziert. Ansicht bitte neu öffnen.',
        outcome: NativeSyncOutcome.nativeImportVerified,
        backupPath: backup,
        checkedAt: DateTime.now(),
      );
    } on JStudiosV080GraphConflict catch (error) {
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.conflict,
        message: error.message,
        checkedAt: DateTime.now(),
      );
    } catch (error) {
      // Never print tokens, URLs or document contents.
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.error,
        message: describeError(error),
        failure: NativeSyncFailure.classify(error),
        checkedAt: DateTime.now(),
      );
    } finally {
      try {
        await repository?.close();
      } finally {
        _endSyntheticOperation();
      }
    }
  }

  Future<JStudiosV080Snapshot?> _loadBaseSnapshot(String? hash) async {
    if (hash == null) {
      return null;
    }
    try {
      final raw = await _storage.readBase(_scope);
      if (raw == null) {
        return null;
      }
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> ||
          json['fingerprint'] != hash ||
          json['tenantId'] != user.tenantId ||
          json['userId'] != user.id) {
        return null;
      }
      final document = json['tables'];
      if (document is! Map<String, dynamic> ||
          document.keys.toSet().length !=
              JStudiosSchoolRepository.syncTables.length ||
          !document.keys.toSet().containsAll(
            JStudiosSchoolRepository.syncTables,
          )) {
        return null;
      }
      final tables = <String, List<Map<String, Object?>>>{};
      for (final name in JStudiosSchoolRepository.syncTables) {
        final rows = document[name];
        if (rows is! List) {
          return null;
        }
        tables[name] = rows.map((item) {
          if (item is! Map<String, dynamic>) {
            throw const FormatException('Baseline ist beschädigt.');
          }
          return Map<String, Object?>.from(item);
        }).toList();
      }
      final snapshot = JStudiosV080Snapshot(tables: tables);
      return snapshot.fingerprint == hash ? snapshot : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _markSuccessful(
    String hash,
    JStudiosV080Snapshot snapshot,
  ) async {
    // Store a verified common ancestor; WITHOUT it, automatic row merging is
    // forbidden. A temporary file prevents partially written baseline JSON.
    if (snapshot.fingerprint != hash) {
      throw StateError(
        'Die bestätigte Basis stimmt nicht mit den Schuldaten überein.',
      );
    }
    _ensureActive();
    if (!_syntheticProbe &&
        _verifiedBase == hash &&
        await _prefs.getString(_baseKey) == hash) {
      await _prefs.setString(
        _timeKey,
        DateTime.now().toUtc().toIso8601String(),
      );
      return;
    }
    final bytes = utf8.encode(
      jsonEncode({
        'tenantId': user.tenantId,
        'userId': user.id,
        'fingerprint': hash,
        'tables': snapshot.canonicalTables,
      }),
    );
    await _storage.writeBase(_scope, bytes);
    await _prefs.setString(_baseKey, hash);
    _verifiedBase = hash;
    await _prefs.setString(_timeKey, DateTime.now().toUtc().toIso8601String());
  }

  Future<JStudiosV080SyncResult> _applyMerged({
    required JStudiosSchoolRepository repository,
    required String token,
    required String rootId,
    required JStudiosV080GraphFile previous,
    required JStudiosV080Snapshot local,
    required JStudiosV080Snapshot cloud,
    required JStudiosV080Snapshot merged,
    bool Function()? mayImport,
  }) async {
    await repository.validateSyncTables(
      merged.tables,
      expectedLocalFingerprint: local.fingerprint,
    );
    // Preserve BOTH ancestors before any remote or local write.
    final localBackup = await _backup(local, prefix: 'merge_local');
    await _backup(cloud, prefix: 'merge_cloud');
    final tokenState = await _graph.read(token);
    if (tokenState.file == null || tokenState.file!.etag != previous.etag) {
      throw const JStudiosV080GraphConflict();
    }
    final latest = JStudiosV080Snapshot(
      tables: await repository.exportSyncTables(),
    );
    if (latest.fingerprint != local.fingerprint) {
      throw StateError(
        'Während des Zusammenführens wurden lokale Daten geändert.',
      );
    }
    final document = JStudiosV080CloudDocument(
      tenantId: user.tenantId,
      userId: user.id,
      snapshot: merged,
      writer: await _deviceId(),
      writtenAt: DateTime.now().toUtc(),
    );
    if (!(mayImport?.call() ?? true)) {
      return const JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.cloudPending,
        message: 'Zusammenführung wartet, bis die Übersicht geöffnet ist.',
        outcome: NativeSyncOutcome.nativeMergeOverview,
      );
    }
    _ensureActive();
    final intent = await _uploadWithIntent(
      token: token,
      rootId: rootId,
      previous: previous,
      json: document.toJson(),
      mergeLocalFingerprint: local.fingerprint,
    );
    final checked = await _graph.read(token);
    _verifyIntent(intent, checked.file);
    final verified = checked.file == null
        ? null
        : JStudiosV080CloudDocument.parse(
            checked.file!.content,
            user.tenantId,
            user.id,
            JStudiosSchoolRepository.syncTables.toSet(),
          );
    if (verified == null ||
        verified.snapshot.fingerprint != merged.fingerprint) {
      throw const JStudiosV080GraphException(
        'Zusammenführung konnte nicht verifiziert werden.',
      );
    }
    if (!(mayImport?.call() ?? true)) {
      return const JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.cloudPending,
        message: 'Cloud-Zusammenführung verfügbar. Lokale Übernahme wartet auf die Übersicht.',
        outcome: NativeSyncOutcome.nativeMergeCloudWaiting,
      );
    }
    _ensureActive();
    await repository.importSyncTables(
      merged.tables,
      expectedLocalFingerprint: local.fingerprint,
      notifyChanges: false,
      mayImport: mayImport,
    );
    final imported = JStudiosV080Snapshot(
      tables: await repository.exportSyncTables(),
    );
    if (imported.fingerprint != merged.fingerprint) {
      throw StateError(
        'Prüfung nach Zusammenführung fehlgeschlagen. Sicherungen behalten!',
      );
    }
    await _markSuccessful(merged.fingerprint, merged);
    await _finishIntent(intent);
    return JStudiosV080SyncResult(
      status: JStudiosV080SyncStatus.current,
      message: 'Unabhängige Änderungen zusammengeführt und verifiziert.',
      outcome: NativeSyncOutcome.nativeMerged,
      backupPath: localBackup,
      checkedAt: DateTime.now(),
    );
  }

  /// Load only metadata and row counts. Nothing is changed on either side.
  Future<JStudiosV080SyncPreview?> preview() async {
    _beginSyntheticOperation();
    JStudiosSchoolRepository? repository;
    try {
      repository = await _openRepository();
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final token = await _accessToken();
      final found = await _graph.read(token);
      if (found.file == null) {
        return null;
      }
      final remote = JStudiosV080CloudDocument.parse(
        found.file!.content,
        user.tenantId,
        user.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      return JStudiosV080SyncPreview(
        local: local,
        cloud: remote.snapshot,
        cloudAt: remote.writtenAt,
        cloudEtag: found.file!.etag,
      );
    } finally {
      try {
        await repository?.close();
      } finally {
        _endSyntheticOperation();
      }
    }
  }

  /// User-invoked only. Never reached from the automatic timer.
  Future<JStudiosV080SyncResult> resolve(
    JStudiosV080Resolution decision, {
    required JStudiosV080SyncPreview preview,
    void Function(String)? onPhase,
  }) async {
    _beginSyntheticOperation();
    JStudiosSchoolRepository? repository;
    try {
      _ensureActive();
      onPhase?.call('Lokale Datenbank öffnen …');
      repository = await _openRepository();
      onPhase?.call('Lokalen Stand für Konfliktlösung prüfen …');
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      onPhase?.call('Microsoft-Sitzung prüfen …');
      final token = await _accessToken();
      final state = await _graph.read(token, onPhase: onPhase);
      final pending = await _pendingResult(state.file);
      if (pending != null) return pending;
      if (state.file == null) {
        throw StateError('Cloud-Stand fehlt. Abbruch.');
      }
      final file = state.file!;
      final cloud = JStudiosV080CloudDocument.parse(
        file.content,
        user.tenantId,
        user.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      ).snapshot;
      if (!preview.matches(local: local, cloud: cloud, etag: file.etag)) {
        return const JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'Datenstand seit Vorschau geändert. Bitte die Versionen erneut vergleichen.',
          outcome: NativeSyncOutcome.nativePreviewChanged,
        );
      }
      if (decision == JStudiosV080Resolution.merge) {
        final ancestor = await _loadBaseSnapshot(
          await _prefs.getString(_baseKey),
        );
        final merged = JStudiosV080SafeMerger.tryMerge(
          base: ancestor,
          local: local,
          cloud: cloud,
        );
        if (merged == null) {
          return const JStudiosV080SyncResult(
            status: JStudiosV080SyncStatus.conflict,
            message: 'Die Änderungen überlappen oder haben kollidierende IDs. Version auswählen.',
            outcome: NativeSyncOutcome.nativeOverlapping,
          );
        }
        return await _applyMerged(
          repository: repository,
          token: token,
          rootId: state.rootId,
          previous: file,
          local: local,
          cloud: cloud,
          merged: merged,
        );
      }
      // Mandatory: backup the TWO states before replacing either one.
      onPhase?.call('Beide Datenstände lokal sichern …');
      final backup = await _backup(local, prefix: 'resolution_local');
      await _backup(cloud, prefix: 'resolution_cloud');
      onPhase?.call('Cloud-Version vor Übernahme erneut prüfen …');
      final checked = await _graph.read(token);
      if (checked.file == null || checked.file!.etag != file.etag) {
        throw const JStudiosV080GraphConflict();
      }
      final latest = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (latest.fingerprint != local.fingerprint) {
        throw StateError('Lokale Daten wurden während der Auswahl geändert.');
      }
      if (decision == JStudiosV080Resolution.cloud) {
        onPhase?.call('Cloud-Version lokal übernehmen …');
        _ensureActive();
        await repository.importSyncTables(
          cloud.tables,
          expectedLocalFingerprint: local.fingerprint,
          notifyChanges: false,
        );
        final imported = JStudiosV080Snapshot(
          tables: await repository.exportSyncTables(),
        );
        if (imported.fingerprint != cloud.fingerprint) {
          throw StateError('Cloud-Import stimmt nicht. Backup aufbewahren.');
        }
        await _markSuccessful(cloud.fingerprint, cloud);
        return JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.current,
          message:
              'Cloud-Version übernommen und verifiziert. Ansicht neu geladen.',
          outcome: NativeSyncOutcome.nativeCloudResolved,
          backupPath: backup,
          checkedAt: DateTime.now(),
        );
      }
      final document = JStudiosV080CloudDocument(
        tenantId: user.tenantId,
        userId: user.id,
        snapshot: local,
        writer: await _deviceId(),
        writtenAt: DateTime.now().toUtc(),
      );
      onPhase?.call('Lokale Version zu OneDrive übertragen …');
      _ensureActive();
      final intent = await _uploadWithIntent(
        token: token,
        rootId: state.rootId,
        previous: file,
        json: document.toJson(),
      );
      onPhase?.call('Konfliktlösung in OneDrive verifizieren …');
      final verified = await _graph.read(token);
      _verifyIntent(intent, verified.file);
      if (verified.file == null) {
        throw StateError('Cloud-Datei fehlt nach Konfliktlösung.');
      }
      final received = JStudiosV080CloudDocument.parse(
        verified.file!.content,
        user.tenantId,
        user.id,
        JStudiosSchoolRepository.syncTables.toSet(),
      );
      if (received.snapshot.fingerprint != local.fingerprint) {
        throw StateError('Lokaler Upload nach Konfliktlösung nicht bestätigt.');
      }
      await _markSuccessful(local.fingerprint, local);
      await _finishIntent(intent);
      final now = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      if (now.fingerprint != local.fingerprint) {
        return JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.localPending,
          message: 'Cloud-Version ersetzt; neue lokale Änderungen warten.',
          outcome: NativeSyncOutcome.nativeCloudReplacedPending,
          backupPath: backup,
          checkedAt: DateTime.now(),
        );
      }
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.current,
        message: 'Lokale Version übernommen und in OneDrive verifiziert.',
        outcome: NativeSyncOutcome.nativeLocalVerified,
        backupPath: backup,
        checkedAt: DateTime.now(),
      );
    } on JStudiosV080GraphConflict catch (_) {
      return const JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.conflict,
        message: 'Cloud wurde während der Entscheidung geändert. Bitte erneut prüfen.',
        outcome: NativeSyncOutcome.nativeCloudChanged,
      );
    } catch (error) {
      return JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.error,
        message: describeError(error),
        failure: NativeSyncFailure.classify(error),
      );
    } finally {
      try {
        await repository?.close();
      } finally {
        _endSyntheticOperation();
      }
    }
  }

  Future<String> _backup(
    JStudiosV080Snapshot snapshot, {
    String prefix = 'before_import',
  }) async {
    // Private app-support directory; never upload these local recovery copies.
    final bytes = utf8.encode(
      jsonEncode({
        'protocol': JStudiosV080Snapshot.schemaVersion,
        'tenantId': user.tenantId,
        'userId': user.id,
        'fingerprint': snapshot.fingerprint,
        'tables': snapshot.canonicalTables,
      }),
    );
    return _storage.writeBackup(_scope, prefix, bytes);
  }

  void dispose() {
    _disposed = true;
    _auth.dispose();
    _graph.dispose();
  }
}

/// UI-facing review exposes only observation and eligibility. Private fields
/// retain exact evidence for revalidation, never for logging or display.
class PendingWriteRecoveryReview {
  const PendingWriteRecoveryReview._({
    required this._owner,
    required this._raw,
    required this.observed,
    required this._local,
    required this._proposed,
    required this._remoteId,
    required this._mergeLocalFingerprint,
    required this._remoteEtag,
    required this._remoteDigest,
  });

  final JStudiosV080SyncService _owner;
  final String _raw;
  final PendingWriteObservation observed;
  final String _local, _proposed;
  final String? _mergeLocalFingerprint;
  final String? _remoteId, _remoteEtag, _remoteDigest;

  bool get localMatchesProposal => _local == _proposed;
  bool get canAcknowledge =>
      observed == PendingWriteObservation.proposedPresent &&
      localMatchesProposal;

  bool get canRecoverMerge =>
      observed == PendingWriteObservation.proposedPresent &&
      !localMatchesProposal &&
      _mergeLocalFingerprint != null &&
      _local == _mergeLocalFingerprint;

  bool _matches(PendingWriteRecoveryReview other) =>
      identical(_owner, other._owner) &&
      _raw == other._raw &&
      observed == other.observed &&
      _local == other._local &&
      _proposed == other._proposed &&
      _mergeLocalFingerprint == other._mergeLocalFingerprint &&
      _remoteId == other._remoteId &&
      _remoteEtag == other._remoteEtag &&
      _remoteDigest == other._remoteDigest;
}

enum JStudiosV080Resolution { local, cloud, merge }

class JStudiosV080SyncPreview {
  const JStudiosV080SyncPreview({
    required this.local,
    required this.cloud,
    required this.cloudAt,
    required this.cloudEtag,
  });
  final JStudiosV080Snapshot local;
  final JStudiosV080Snapshot cloud;
  final DateTime cloudAt;
  final String cloudEtag;

  bool matches({
    required JStudiosV080Snapshot local,
    required JStudiosV080Snapshot cloud,
    required String etag,
  }) =>
      this.local.fingerprint == local.fingerprint &&
      this.cloud.fingerprint == cloud.fingerprint &&
      cloudEtag == etag;

  int count(JStudiosV080Snapshot snapshot, String table) =>
      snapshot.tables[table]?.length ?? 0;
}
