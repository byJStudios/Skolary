import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/microsoft_user.dart';
import '../../domain/sync/manual_sync_review.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'graph_client.dart';
import 'private_web_sync_baseline.dart';

enum PrivateWebReceiveStatus {
  current,
  received,
  noCloud,
  localPending,
  conflict,
  paused,
  blocked,
  authorizationRequired,
}

class PrivateWebReceiveResult {
  const PrivateWebReceiveResult(this.status, {this.imported = false});
  final PrivateWebReceiveStatus status;
  final bool imported;
}

/// Automatic receive-only half of the existing native snapshot protocol.
/// All real cloud requests are GET. Local replacement is allowed only for
/// an empty first workspace or a verified, unchanged common ancestor.
class PrivateWebReceiveService {
  PrivateWebReceiveService({
    http.Client? client,
    bool respectRevisionFence = false,
  }) : _graph = JStudiosV080GraphAppRoot(
         client: client,
         browserSignedUrlsOnly: true,
         readOnly: true,
         respectRevisionFence: respectRevisionFence,
       );
  final JStudiosV080GraphAppRoot _graph;
  bool _busy = false;

  Future<PrivateWebReceiveResult> run({
    required MicrosoftUser user,
    required JStudiosSchoolRepository repository,
    required SqliteSyncStorage storage,
    required Future<String> Function() tokenProvider,
    required bool Function() sessionActive,
    required bool Function() mayImport,
  }) async {
    if (_busy) throw StateError('Receive already in progress.');
    _busy = true;
    bool imported = false;
    void requireActive() {
      if (!sessionActive()) throw StateError('Workspace closed.');
    }

    Future<JStudiosV080Snapshot> local() async =>
        JStudiosV080Snapshot(tables: await repository.exportSyncTables());
    try {
      requireActive();
      final schoolFile = JStudiosSchoolRepository.scopedFileName(
        user.tenantId,
        user.id,
      );
      if (repository.accountScope != schoolFile ||
          storage.scope !=
              RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
                  .firstMatch(schoolFile)
                  ?.group(1)) {
        throw StateError('Wrong receive account.');
      }
      final scope = storage.scope;
      if (await storage.readPendingWrite(scope) != null) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
      }
      final raw = await storage.readBase(scope);
      final base = raw == null
          ? null
          : PrivateWebSyncBaseline.decode(raw, user);
      final before = await local();
      requireActive();
      final token = await tokenProvider();
      requireActive();
      final file = (await _graph.read(token, forceFresh: true)).file;
      requireActive();
      final remote = file == null
          ? null
          : PrivateWebSyncBaseline.verify(
              user: user,
              itemId: file.id,
              etag: file.etag,
              rawDocument: file.content,
            );
      if ((await local()).fingerprint != before.fingerprint) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.conflict);
      }
      requireActive();
      final plan = ManualSyncReview.compare(
        local: before,
        cloud: remote?.document.snapshot,
        verifiedBase: base?.document.snapshot,
        baseInvalid: false,
        pendingWrite: false,
        cloudIdentityChanged:
            base != null && remote != null && base.itemId != remote.itemId,
      );
      switch (plan.action) {
        case ManualSyncAction.initialUpload:
          return PrivateWebReceiveResult(
            before.isEmpty
                ? PrivateWebReceiveStatus.noCloud
                : PrivateWebReceiveStatus.localPending,
          );
        case ManualSyncAction.localChanges:
          return const PrivateWebReceiveResult(
            PrivateWebReceiveStatus.localPending,
          );
        case ManualSyncAction.mergeCandidate:
        case ManualSyncAction.conflictingChanges:
        case ManualSyncAction.noCommonBase:
        case ManualSyncAction.cloudMissing:
          return const PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
          );
        case ManualSyncAction.storageInvalid:
        case ManualSyncAction.pendingWrite:
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
        case ManualSyncAction.identical:
        case ManualSyncAction.initialDownload:
        case ManualSyncAction.cloudChanges:
          break;
      }
      final confirmed = remote!;
      final next = confirmed.document.snapshot;
      final needsImport = before.fingerprint != next.fingerprint;
      // An unexpectedly empty remote must not automatically erase local data.
      if (needsImport && next.isEmpty && !before.isEmpty) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.conflict);
      }
      if (needsImport && !mayImport()) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.paused);
      }
      if (!needsImport && raw == confirmed.encode()) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.current);
      }
      await repository.validateBackupTables(
        next.tables,
        expectedLocalFingerprint: before.fingerprint,
      );
      if (needsImport && !before.isEmpty) {
        final recovery = jsonEncode({
          'fingerprint': before.fingerprint,
          'tables': before.canonicalTables,
        });
        final backup = await storage.writeBackup(
          scope,
          'receive_local',
          utf8.encode(recovery),
        );
        final restored = await storage.readBackup(scope, backup);
        if (restored != recovery) {
          throw StateError('Local recovery not verified.');
        }
      }
      requireActive();
      final latest = (await _graph.read(token, forceFresh: true)).file;
      requireActive();
      if (latest == null ||
          latest.id != confirmed.itemId ||
          latest.etag != confirmed.etag ||
          latest.content != confirmed.rawDocument ||
          (await local()).fingerprint != before.fingerprint ||
          await storage.readBase(scope) != raw ||
          await storage.readPendingWrite(scope) != null) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.conflict);
      }
      requireActive();
      if (needsImport) {
        if (!mayImport()) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.paused);
        }
        await repository.importSyncTables(
          next.tables,
          expectedLocalFingerprint: before.fingerprint,
          mayImport: () => sessionActive() && mayImport(),
        );
        imported = true;
      }
      requireActive();
      if ((await local()).fingerprint != next.fingerprint) {
        return PrivateWebReceiveResult(
          PrivateWebReceiveStatus.conflict,
          imported: imported,
        );
      }
      await storage.replaceConfirmedBase(
        scope,
        expected: raw,
        bytes: utf8.encode(confirmed.encode()),
      );
      requireActive();
      return PrivateWebReceiveResult(
        needsImport
            ? PrivateWebReceiveStatus.received
            : PrivateWebReceiveStatus.current,
        imported: imported,
      );
    } catch (_) {
      // If import completed but base persistence failed, report it honestly;
      // the next review may recognize identical contents, never replay a PUT.
      return PrivateWebReceiveResult(
        PrivateWebReceiveStatus.blocked,
        imported: imported,
      );
    } finally {
      _busy = false;
    }
  }

  void dispose() => _graph.dispose();
}
