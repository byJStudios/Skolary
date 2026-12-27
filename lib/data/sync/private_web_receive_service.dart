import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../../core/microsoft_user.dart';
import '../../domain/sync/manual_sync_review.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/snapshot_merge.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'graph_client.dart';
import 'private_web_sync_baseline.dart';
import 'pending_write.dart';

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
  const PrivateWebReceiveResult(
    this.status, {
    this.imported = false,
    this.diagnosticCode,
    this.connectionInterrupted = false,
  });
  final PrivateWebReceiveStatus status;
  final bool connectionInterrupted;
  final bool imported;

  /// Fixed, non-sensitive support code; never contains account data or URLs.
  final String? diagnosticCode;
}

/// The released receive path stays read-only. The opt-in write lane uses
/// the same verified ancestor, durable intent and exact cloud readback.
/// Production activation is a separate release decision.
class PrivateWebReceiveService {
  PrivateWebReceiveService({
    http.Client? client,
    bool respectRevisionFence = false,
    this.enableWrites = false,
  }) : _graph = JStudiosV080GraphAppRoot(
         client: client,
         browserSignedUrlsOnly: true,
         readOnly: !enableWrites,
         respectRevisionFence: respectRevisionFence || enableWrites,
       ),
       _probeNonce = null;

  /// Only the isolated AppFolder capability fixture may use this namespace.
  /// It cannot target the production file or a real school identity.
  PrivateWebReceiveService.tenantProbe({
    required String nonce,
    required http.Client client,
  }) : _graph = JStudiosV080GraphAppRoot.tenantProbe(
         nonce: nonce,
         client: client,
       ),
       _probeNonce = nonce,
       enableWrites = true;

  final JStudiosV080GraphAppRoot _graph;
  final String? _probeNonce;
  final bool enableWrites;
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
    var failureStage = 'W02';
    void requireActive() {
      if (!sessionActive()) throw StateError('Workspace closed.');
    }

    Future<JStudiosV080Snapshot> local() async =>
        JStudiosV080Snapshot(tables: await repository.exportSyncTables());
    try {
      requireActive();
      if (_probeNonce != null &&
          (user.tenantId != 'synthetic-tenant-probe' ||
              user.id != 'synthetic-$_probeNonce')) {
        throw StateError('Wrong synthetic receive account.');
      }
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
      final pendingRaw = await storage.readPendingWrite(scope);
      if (pendingRaw != null && !enableWrites) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
      }
      final raw = await storage.readBase(scope);
      final base = raw == null
          ? null
          : PrivateWebSyncBaseline.decode(raw, user);
      final pending = pendingRaw == null
          ? null
          : PendingWriteIntent.parse(pendingRaw, scope);
      final before = await local();
      requireActive();
      final token = await tokenProvider();
      requireActive();
      failureStage = 'W03';
      final observed = await _graph.read(token, forceFresh: true);
      failureStage = 'W04';
      final file = observed.file;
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
      String recovery(JStudiosV080Snapshot snapshot) => jsonEncode({
        'fingerprint': snapshot.fingerprint,
        'tables': snapshot.canonicalTables,
      });

      Future<PrivateWebReceiveResult> confirm(
        PendingWriteIntent intent,
        String intentRaw,
      ) async {
        requireActive();
        final latest = await _graph.read(token, forceFresh: true);
        final actual = latest.file;
        if (latest.rootId != observed.rootId ||
            intent.observe(
                  id: actual?.id,
                  etag: actual?.etag,
                  content: actual?.content,
                ) !=
                PendingWriteObservation.proposedPresent ||
            await storage.readBase(scope) != raw ||
            await storage.readPendingWrite(scope) != intentRaw) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
        }
        final confirmed = PrivateWebSyncBaseline.verify(
          user: user,
          itemId: actual!.id,
          etag: actual.etag,
          rawDocument: actual.content,
        );
        final next = confirmed.document.snapshot;
        final saved = await storage.readPendingBrowserRecovery(
          scope,
          intentRaw,
        );
        final original = jsonDecode(saved.local);
        if (original is! Map ||
            original['fingerprint'] !=
                (intent.mergeLocalFingerprint ?? next.fingerprint) ||
            (intent.previousDigest == null
                ? saved.cloud != 'null'
                : PendingWriteIntent.digest(saved.cloud) !=
                      intent.previousDigest)) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
        }
        final now = await local();
        final differentLocal = now.fingerprint != next.fingerprint;
        // A confirmed ordinary upload is the common ancestor even if the
        // user has made subsequent local edits. No local import is needed.
        // An interrupted merge may import only over its exact original state.
        final needsImport =
            differentLocal && intent.mergeLocalFingerprint != null;
        if (needsImport &&
            (intent.mergeLocalFingerprint != now.fingerprint ||
                (next.isEmpty && !now.isEmpty))) {
          return const PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
          );
        }
        if (needsImport && !mayImport()) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.paused);
        }
        await repository.validateBackupTables(
          next.tables,
          expectedLocalFingerprint: now.fingerprint,
        );
        // Original local and cloud snapshots are already durable in the
        // same transaction as the pending write.
        requireActive();
        final checked = await _graph.read(token, forceFresh: true);
        if (checked.rootId != latest.rootId ||
            checked.file?.id != actual.id ||
            checked.file?.etag != actual.etag ||
            checked.file?.content != actual.content ||
            (await local()).fingerprint != now.fingerprint ||
            await storage.readBase(scope) != raw ||
            await storage.readPendingWrite(scope) != intentRaw) {
          return const PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
          );
        }
        requireActive();
        if (needsImport) {
          if (!mayImport()) {
            return const PrivateWebReceiveResult(
              PrivateWebReceiveStatus.paused,
            );
          }
          await repository.importSyncTables(
            next.tables,
            expectedLocalFingerprint: now.fingerprint,
            mayImport: () => sessionActive() && mayImport(),
          );
          imported = true;
        }
        requireActive();
        final localAfter = await local();
        if (needsImport && localAfter.fingerprint != next.fingerprint) {
          return PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
            imported: imported,
          );
        }
        // A competing native writer may commit while a local merge is
        // being applied. Do not erase the recovery journal in that case.
        final finalCloud = await _graph.read(token, forceFresh: true);
        requireActive();
        if (finalCloud.rootId != checked.rootId ||
            finalCloud.file?.id != actual.id ||
            finalCloud.file?.etag != actual.etag ||
            finalCloud.file?.content != actual.content ||
            (await local()).fingerprint != localAfter.fingerprint) {
          return PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
            imported: imported,
          );
        }
        requireActive();
        await storage.confirmBrowserWrite(
          scope,
          expectedBase: raw,
          expectedPending: intentRaw,
          bytes: utf8.encode(confirmed.encode()),
        );
        requireActive();
        return PrivateWebReceiveResult(
          localAfter.fingerprint != next.fingerprint
              ? PrivateWebReceiveStatus.localPending
              : imported
              ? PrivateWebReceiveStatus.received
              : PrivateWebReceiveStatus.current,
          imported: imported,
        );
      }

      if (pending != null) {
        failureStage = 'W05';
        // Never repeat an uncertain PUT. Only an exact confirmed proposal
        // can advance the baseline; unchanged/diverged stays for review.
        return await confirm(pending, pendingRaw!);
      }

      final plan = ManualSyncReview.compare(
        local: before,
        cloud: remote?.document.snapshot,
        verifiedBase: base?.document.snapshot,
        baseInvalid: false,
        pendingWrite: false,
        cloudIdentityChanged:
            base != null && remote != null && base.itemId != remote.itemId,
      );
      final wantsWrite =
          plan.action == ManualSyncAction.localChanges ||
          (plan.action == ManualSyncAction.initialUpload && !before.isEmpty) ||
          plan.action == ManualSyncAction.mergeCandidate;
      if (enableWrites && wantsWrite) {
        failureStage = 'W06';
        if (!mayImport()) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.paused);
        }
        final merging = plan.action == ManualSyncAction.mergeCandidate;
        final proposed = merging
            ? JStudiosV080SafeMerger.tryMerge(
                base: base?.document.snapshot,
                local: before,
                cloud: remote!.document.snapshot,
              )
            : before;
        if (proposed == null ||
            (proposed.isEmpty &&
                remote != null &&
                !remote.document.snapshot.isEmpty)) {
          return const PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
          );
        }
        await repository.validateBackupTables(
          proposed.tables,
          expectedLocalFingerprint: before.fingerprint,
        );
        requireActive();
        final checked = await _graph.read(token, forceFresh: true);
        if (checked.rootId != observed.rootId ||
            checked.file?.id != file?.id ||
            checked.file?.etag != file?.etag ||
            checked.file?.content != file?.content ||
            (await local()).fingerprint != before.fingerprint ||
            await storage.readBase(scope) != raw ||
            await storage.readPendingWrite(scope) != null) {
          return const PrivateWebReceiveResult(
            PrivateWebReceiveStatus.conflict,
          );
        }
        requireActive();
        if (!mayImport()) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.paused);
        }
        final random = Random.secure();
        final writer =
            'web-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
        final json = JStudiosV080CloudDocument(
          tenantId: user.tenantId,
          userId: user.id,
          snapshot: proposed,
          writer: writer,
          writtenAt: DateTime.now().toUtc(),
        ).toJson();
        if (utf8.encode(json).length > JStudiosV080GraphAppRoot.maxBytes) {
          return const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
        }
        final intent = PendingWriteIntent(
          scope: scope,
          proposed: json,
          previousId: file?.id,
          previousEtag: file?.etag,
          previousDigest: file == null
              ? null
              : PendingWriteIntent.digest(file.content),
          mergeLocalFingerprint: merging ? before.fingerprint : null,
        );
        final intentRaw = intent.toJson();
        await storage.prepareBrowserWrite(
          scope,
          expectedBase: raw,
          bytes: utf8.encode(intentRaw),
          localRecovery: recovery(before),
          cloudRecovery: remote?.rawDocument ?? 'null',
        );
        var commitAttempted = false;
        try {
          if (!sessionActive() ||
              !mayImport() ||
              (await local()).fingerprint != before.fingerprint) {
            await storage.cancelUnsentBrowserWrite(scope, intentRaw);
            return const PrivateWebReceiveResult(
              PrivateWebReceiveStatus.paused,
            );
          }
          await _graph.upload(
            token: token,
            rootId: checked.rootId,
            previous: checked.file,
            json: json,
            mayCommit: () => sessionActive() && mayImport(),
            onCommitAttempt: () => commitAttempted = true,
          );
        } catch (_) {
          // A failed session creation or a cancelled preparation cannot
          // have sent the payload. Only that proven case may be discarded.
          // An attempted PUT, including a timeout, retains the full journal.
          if (!commitAttempted) {
            await storage.cancelUnsentBrowserWrite(scope, intentRaw);
          }
          rethrow;
        }
        return await confirm(intent, intentRaw);
      }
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
      // A nonempty local snapshot may be replaced automatically only when
      // its exact verified ancestor is still durably stored as the base.
      // Keep that base intact across an interrupted import; rotate a single
      // recovery slot atomically when the successor is confirmed.
      if (needsImport &&
          !before.isEmpty &&
          (base == null ||
              base.document.snapshot.fingerprint != before.fingerprint)) {
        return const PrivateWebReceiveResult(PrivateWebReceiveStatus.conflict);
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
        preserveReceiveAncestor:
            base != null &&
            base.document.snapshot.fingerprint != next.fingerprint,
      );
      requireActive();
      return PrivateWebReceiveResult(
        needsImport
            ? PrivateWebReceiveStatus.received
            : PrivateWebReceiveStatus.current,
        imported: imported,
      );
    } on JStudiosV080GraphUnauthorized {
      return PrivateWebReceiveResult(
        PrivateWebReceiveStatus.authorizationRequired,
        imported: imported,
      );
    } catch (error) {
      // On an uncertain upload the persisted intent remains. Recovery reads
      // exact remote bytes; it never repeats the PUT automatically. Only
      // fixed support codes are exposed; never exception text or signed URLs.
      final downloadCode = error is JStudiosV080GraphException
          ? RegExp(r'\bD0[23]\b').firstMatch(error.message)?.group(0)
          : null;
      return PrivateWebReceiveResult(
        PrivateWebReceiveStatus.blocked,
        imported: imported,
        diagnosticCode: downloadCode ?? failureStage,
        connectionInterrupted: isSyncConnectionFailure(error),
      );
    } finally {
      _busy = false;
    }
  }

  void dispose() => _graph.dispose();
}
