import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/microsoft_user.dart';
import '../../domain/backup/school_backup_codec.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/manual_sync_review.dart';
import 'private_web_sync_baseline.dart';

import '../school_repository.dart';
import 'graph_client.dart';
import 'pending_write.dart';
import 'private_web_write_recovery.dart';

enum PrivateWebSyncComparison { absent, identical, different }

typedef CloudBackupExporter = Future<Uint8List> Function(
  PrivateWebCloudBackupTicket ticket,
  String password,
);
typedef InitialBaselineConfirmer = Future<void> Function(
  PrivateWebCloudBackupTicket ticket,
);

/// An opaque, account-bound point-in-time proof. No record content or token
/// is retained. The item/version/digest never reach UI text or logs.
class PrivateWebCloudBackupTicket {
  const PrivateWebCloudBackupTicket._(
    this._user,
    this._id,
    this._etag,
    this._digest,
  );
  final MicrosoftUser _user;
  final String _id, _etag, _digest;
}

/// Only counts, status and timestamps are rendered. A private proof and
/// optional session-bound exporter permit an explicit encrypted download.
class PrivateWebSyncInspection {
  const PrivateWebSyncInspection({
    required this.comparison,
    required this.localRows,
    required this.cloudRows,
    required this.cloudWrittenAt,
    required this.checkedAt,
  }) : _ticket = null,
       _exporter = null,
       _confirmer = null,
       manualReview = null,
       writeRecovery = null;

  const PrivateWebSyncInspection._({
    required this.comparison,
    required this.localRows,
    required this.cloudRows,
    required this.cloudWrittenAt,
    required this.checkedAt,
    required this._ticket,
    this._exporter,
    this._confirmer,
    this.manualReview,
    this.writeRecovery,
  });

  final PrivateWebSyncComparison comparison;
  final int localRows;
  final int? cloudRows;
  final DateTime? cloudWrittenAt;
  final DateTime checkedAt;
  final PrivateWebCloudBackupTicket? _ticket;
  final CloudBackupExporter? _exporter;
  final InitialBaselineConfirmer? _confirmer;
  final ManualSyncReview? manualReview;
  final PrivateWebWriteRecoveryReview? writeRecovery;

  bool get canConfirmInitialBaseline =>
      _confirmer != null &&
      _ticket != null &&
      manualReview?.action == ManualSyncAction.identical &&
      manualReview?.hasVerifiedBase == false;

  PrivateWebSyncInspection withInitialBaselineConfirmer(
    InitialBaselineConfirmer confirmer,
  ) => PrivateWebSyncInspection._(
    comparison: comparison,
    localRows: localRows,
    cloudRows: cloudRows,
    cloudWrittenAt: cloudWrittenAt,
    checkedAt: checkedAt,
    ticket: _ticket,
    exporter: _exporter,
    confirmer: confirmer,
    manualReview: manualReview,
    writeRecovery: writeRecovery,
  );

  Future<void> confirmInitialBaseline() async {
    if (!canConfirmInitialBaseline) {
      throw StateError('Initial baseline unavailable.');
    }
    await _confirmer!(_ticket!);
  }

  bool get canExportCloudBackup => _ticket != null && _exporter != null;

  PrivateWebSyncInspection withCloudBackupExporter(
    CloudBackupExporter exporter,
  ) => _ticket == null
      ? this
      : PrivateWebSyncInspection._(
          comparison: comparison,
          localRows: localRows,
          cloudRows: cloudRows,
          cloudWrittenAt: cloudWrittenAt,
          checkedAt: checkedAt,
          ticket: _ticket,
          exporter: exporter,
          confirmer: _confirmer,
          manualReview: manualReview,
          writeRecovery: writeRecovery,
        );

  Future<Uint8List> createEncryptedCloudBackup(String password) async {
    if (!canExportCloudBackup) throw StateError('Cloud backup unavailable.');
    return _exporter!(_ticket!, password);
  }
}

/// Read-only cloud preflight, encrypted export and explicit initial local
/// baseline confirmation. Never imports school records or uploads.
class PrivateWebSyncInspector {
  PrivateWebSyncInspector({
    http.Client? client,
    bool respectRevisionFence = false,
  }) : _graph = JStudiosV080GraphAppRoot(
         client: client,
         browserSignedUrlsOnly: true,
         readOnly: true,
         respectRevisionFence: respectRevisionFence,
       );

  final JStudiosV080GraphAppRoot _graph;
  static Set<String> get _tables => JStudiosSchoolRepository.syncTables.toSet();

  static int _rows(JStudiosV080Snapshot snapshot) =>
      snapshot.tables.values.fold(0, (n, rows) => n + rows.length);

  void _requireActive(bool Function() sessionActive) {
    if (!sessionActive()) throw StateError('Browser session ended.');
  }

  Future<PrivateWebSyncInspection> inspect({
    required MicrosoftUser user,
    required String token,
    required Future<JStudiosV080Snapshot> Function() readLocal,
    required bool Function() sessionActive,
    Future<PrivateWebBaselineState> Function()? readBaseline,
    PrivateWebRecoveryReader? readPendingRecovery,
    Future<void> Function(JStudiosV080Snapshot)? validateRecovery,
  }) async {
    _requireActive(sessionActive);
    final before = await readLocal();
    final expected = _tables;
    if (before.tables.length != expected.length ||
        !before.tables.keys.toSet().containsAll(expected)) {
      throw const FormatException('Unexpected local table set.');
    }
    _requireActive(sessionActive);
    final state = await _graph.read(token);
    _requireActive(sessionActive);
    final file = state.file;
    final cloud = file == null
        ? null
        : JStudiosV080CloudDocument.parse(
            file.content,
            user.tenantId,
            user.id,
            expected,
          );
    ManualSyncReview? plan;
    if (readBaseline != null) {
      PrivateWebSyncBaseline? base;
      var invalid = false;
      var pending = false;
      try {
        final state = await readBaseline();
        pending = state.pending;
        if (state.raw != null) {
          base = PrivateWebSyncBaseline.decode(state.raw!, user);
        }
      } catch (_) {
        invalid = true;
      }
      plan = ManualSyncReview.compare(
        local: before,
        cloud: cloud?.snapshot,
        verifiedBase: base?.document.snapshot,
        baseInvalid: invalid,
        pendingWrite: pending,
        cloudIdentityChanged:
            base != null && file != null && base.itemId != file.id,
      );
    }
    PrivateWebWriteRecoveryReview? writeRecovery;
    if (plan?.action == ManualSyncAction.pendingWrite &&
        readPendingRecovery != null &&
        validateRecovery != null) {
      try {
        writeRecovery = await PrivateWebWriteRecoveryReview.inspect(
          user: user,
          read: readPendingRecovery,
          sessionActive: sessionActive,
          validate: validateRecovery,
          remoteId: file?.id,
          remoteEtag: file?.etag,
          remoteContent: file?.content,
        );
      } catch (_) {
        // Older or damaged journals remain blocked; never invent a recovery.
        _requireActive(sessionActive);
      }
    }
    final after = await readLocal();
    _requireActive(sessionActive);
    if (after.fingerprint != before.fingerprint) {
      throw StateError('Local data changed during inspection.');
    }
    return PrivateWebSyncInspection._(
      comparison: cloud == null
          ? PrivateWebSyncComparison.absent
          : cloud.snapshot.fingerprint == before.fingerprint
          ? PrivateWebSyncComparison.identical
          : PrivateWebSyncComparison.different,
      localRows: _rows(before),
      cloudRows: cloud == null ? null : _rows(cloud.snapshot),
      cloudWrittenAt: cloud?.writtenAt,
      checkedAt: DateTime.now(),
      manualReview: plan,
      writeRecovery: writeRecovery,
      ticket: file == null
          ? null
          : PrivateWebCloudBackupTicket._(
              user,
              file.id,
              file.etag,
              PendingWriteIntent.digest(file.content),
            ),
    );
  }

  /// Fetch the exact previously reviewed version, validate it through the
  /// repository's rollback-only schema check and emit only authenticated
  /// encrypted bytes in the existing account-bound school-backup format.
  Future<Uint8List> exportEncryptedCloudBackup({
    required MicrosoftUser user,
    required String token,
    required PrivateWebCloudBackupTicket ticket,
    required String password,
    required bool Function() sessionActive,
    required Future<void> Function(JStudiosV080Snapshot) validateSnapshot,
  }) async {
    _requireActive(sessionActive);
    if (!identical(user, ticket._user)) {
      throw StateError('Cloud review belongs to another session.');
    }
    final file = (await _graph.read(token, forceFresh: true)).file;
    _requireActive(sessionActive);
    if (file == null ||
        file.id != ticket._id ||
        file.etag != ticket._etag ||
        PendingWriteIntent.digest(file.content) != ticket._digest) {
      throw StateError('Cloud version changed since review.');
    }
    final cloud = JStudiosV080CloudDocument.parse(
      file.content,
      user.tenantId,
      user.id,
      _tables,
    );
    await validateSnapshot(cloud.snapshot);
    _requireActive(sessionActive);
    final bytes = await SchoolBackupCodec().encode(
      snapshot: cloud.snapshot,
      accountScope: JStudiosSchoolRepository.scopedFileName(
        user.tenantId,
        user.id,
      ),
      password: password,
      // Preserve source data timestamp for the existing restore review.
      createdAt: cloud.writtenAt,
    );
    _requireActive(sessionActive);
    return bytes;
  }

  /// Initial common ancestor only. Both sides must still match the exact
  /// reviewed cloud file. The writer must refuse any established base or
  /// pending intent atomically. No cloud write, no school table mutation.
  Future<void> confirmInitialBaseline({
    required MicrosoftUser user,
    required String token,
    required PrivateWebCloudBackupTicket ticket,
    required bool Function() sessionActive,
    required Future<JStudiosV080Snapshot> Function() readLocal,
    required Future<void> Function(JStudiosV080Snapshot) validateSnapshot,
    required Future<void> Function(List<int>) persistInitial,
  }) async {
    _requireActive(sessionActive);
    if (!identical(user, ticket._user)) throw StateError('Wrong session.');
    final before = await readLocal();
    final file = (await _graph.read(token, forceFresh: true)).file;
    _requireActive(sessionActive);
    if (file == null ||
        file.id != ticket._id ||
        file.etag != ticket._etag ||
        PendingWriteIntent.digest(file.content) != ticket._digest) {
      throw StateError('Cloud changed since review.');
    }
    final base = PrivateWebSyncBaseline.verify(
      user: user,
      itemId: file.id,
      etag: file.etag,
      rawDocument: file.content,
    );
    if (before.fingerprint != base.document.snapshot.fingerprint) {
      throw StateError('Local and cloud snapshots are not identical.');
    }
    await validateSnapshot(base.document.snapshot);
    final after = await readLocal();
    _requireActive(sessionActive);
    if (after.fingerprint != before.fingerprint) {
      throw StateError('Local changed.');
    }
    await persistInitial(utf8.encode(base.encode()));
    _requireActive(sessionActive);
  }

  void dispose() => _graph.dispose();
}
