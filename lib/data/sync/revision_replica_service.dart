import 'graph_client.dart';

import 'dart:convert';

import '../../domain/sync/revision_replica_plan.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/revision_conflict_review.dart';
import '../../domain/sync/snapshot_merge.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/sync_revision.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_transport.dart';

enum RevisionReplicaStatus {
  current,
  published,
  received,
  conflict,
  paused,
  pending,
  blocked,
}

enum RevisionReplicaBlockReason { historyCapacity, connection, authorization }

class RevisionReplicaResult {
  factory RevisionReplicaResult.blocked(Object error) => RevisionReplicaResult(
    RevisionReplicaStatus.blocked,
    reason: error is JStudiosV080GraphUnauthorized
        ? RevisionReplicaBlockReason.authorization
        : isSyncConnectionFailure(error)
        ? RevisionReplicaBlockReason.connection
        : null,
  );
  const RevisionReplicaResult(
    this.status, {
    this.imported = false,
    this.reason,
  });
  final RevisionReplicaStatus status;
  final bool imported;
  final RevisionReplicaBlockReason? reason;
}

/// Point-in-time recovery information, never a permission to replay or abort.
enum RevisionPendingStatus {
  none,
  busy,
  writeUnconfirmed,
  writeVerified,
  receiveReady,
  receiveApplied,
  receiveDiverged,
  blocked,
}

class RevisionPendingReview {
  const RevisionPendingReview(this.status, {this.revisionId, this.retryTicket});
  final RevisionPendingStatus status;
  final String? revisionId, retryTicket;
}

final _hash = RegExp(r'^[a-f0-9]{64}$');

enum _IntentKind { local, merge, receive, bootstrap, epochCarry }

class _Intent {
  const _Intent(this.kind, this.revision, this.local, this.seen);
  final _IntentKind kind;
  final SyncRevision revision;
  final String local;
  final Set<String> seen;
  String encode() => jsonEncode({
    'format': 'skolary-replica-intent-v1',
    'kind': kind.name,
    'revision': revision.raw,
    'local': local,
    'seen': seen.toList()..sort(),
  });
  static _Intent decode(String raw, RevisionTransport transport) {
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 5 ||
        v['format'] != 'skolary-replica-intent-v1' ||
        v['kind'] is! String ||
        v['revision'] is! String ||
        v['local'] is! String ||
        !_hash.hasMatch(v['local'] as String)) {
      throw const FormatException('Invalid replica intent.');
    }
    final kind = _IntentKind.values.byName(v['kind'] as String);
    final content = v['revision'] as String;
    final rev = SyncRevision.parse(
      content,
      expectedId: SyncRevision.digest(content),
      tenant: transport.tenantId,
      user: transport.user,
      tables: JStudiosV080SafeMerger.keys.keys.toSet(),
    );
    final seen = parseRevisionIds(v['seen']);
    if (!seen.containsAll(rev.parents) ||
        (kind == _IntentKind.receive && !seen.contains(rev.id))) {
      throw const FormatException('Invalid intent lineage.');
    }
    return _Intent(kind, rev, v['local'] as String, seen);
  }
}

/// One bounded synchronization step, shared Dart implementation for native
/// and browser. Isolated synthetic identity/transport only. The production
/// v080 snapshot is deliberately not writable by this class.
class RevisionReplicaService {
  RevisionReplicaService({
    required this.transport,
    required this.repository,
    required this.storage,
    required this.writer,
    required this.mayImport,
    this.reviewedCreate,
  }) {
    final expected = JStudiosSchoolRepository.scopedFileName(
      transport.tenantId,
      transport.user,
    );
    if (repository.accountScope != expected ||
        expected != 'school_${storage.scope}.sqlite' ||
        !storage.isRevisionStore ||
        writer.isEmpty ||
        writer.length > 64) {
      throw ArgumentError('Foreign revision replica scope.');
    }
  }
  final RevisionTransport transport;
  final JStudiosSchoolRepository repository;
  final SqliteSyncStorage storage;
  final String writer;
  final bool Function() mayImport;
  final Future<void> Function(
    SyncRevision revision,
    String? base,
    String pending,
    Set<String> seen,
    String local,
    String ticket,
  )?
  reviewedCreate;
  bool _busy = false;
  String get _scope => storage.scope;
  void _active() {
    if (!transport.active()) throw StateError('Replica session ended.');
  }

  Future<JStudiosV080Snapshot> _snapshot() async =>
      JStudiosV080Snapshot(tables: await repository.exportSyncTables());
  Future<RevisionReplicaResult> run() => _run(bootstrap: false);

  /// The epoch publisher atomically adopts a successor together with this
  /// journal. It alone may dispatch the create once; ordinary recovery
  /// only reads back the exact revision and imports through the usual gate.
  static List<int> epochCarryIntent({
    required SyncRevision revision,
    required String localFingerprint,
    required Set<String> seen,
  }) => utf8.encode(
    _Intent(_IntentKind.epochCarry, revision, localFingerprint, seen).encode(),
  );

  /// Validate a durable intent against the already verified active graph.
  /// This is a read-only check, not a replay permit. An unconfirmed upload
  /// may legitimately be absent from the graph.
  static void verifyEpochJournalIntent({
    required String raw,
    required RevisionTransport scope,
    required SyncRevisionGraph graph,
    required RevisionReplicaLineage lineage,
    required bool awaitingCarry,
  }) {
    final intent = _Intent.decode(raw, scope);
    final revision = intent.revision;
    final remote = graph[revision.id];
    if (intent.encode() != raw ||
        !graph.ids.containsAll(intent.seen) ||
        !intent.seen.containsAll(lineage.seen) ||
        intent.kind == _IntentKind.bootstrap ||
        (intent.kind == _IntentKind.epochCarry) != awaitingCarry ||
        (remote != null && remote.raw != revision.raw)) {
      throw StateError('Invalid epoch pending evidence.');
    }
    switch (intent.kind) {
      case _IntentKind.local:
        if (lineage.base == null ||
            revision.parents.length != 1 ||
            revision.parents.single != lineage.base ||
            revision.document.snapshot.fingerprint != intent.local ||
            intent.seen.contains(revision.id)) {
          throw StateError('Invalid pending local append.');
        }
      case _IntentKind.merge:
        if (lineage.base == null ||
            revision.parents.length < 2 ||
            intent.seen.contains(revision.id)) {
          throw StateError('Invalid pending merge.');
        }
      case _IntentKind.receive:
        if (remote?.raw != revision.raw) {
          throw StateError('Pending receive missing.');
        }
      case _IntentKind.epochCarry:
        if (lineage.base != null ||
            lineage.seen.length != intent.seen.length ||
            (intent.seen.contains(revision.id)
                ? remote?.raw != revision.raw
                : revision.parents.length != 1)) {
          throw StateError('Invalid pending carry.');
        }
      case _IntentKind.bootstrap:
        throw StateError('Epoch bootstrap forbidden.');
    }
  }

  /// Explicit synthetic initialization only; never recreate a missing graph.
  Future<RevisionReplicaResult> initialize() => _run(bootstrap: true);

  /// Inspect the exact durable journal without a new upload, import, or
  /// journal mutation. A missing readback is uncertainty, not proof of failure.
  Future<RevisionPendingReview> inspectPending() async {
    const blocked = RevisionPendingReview(RevisionPendingStatus.blocked);
    if (_busy) return const RevisionPendingReview(RevisionPendingStatus.busy);
    _busy = true;
    try {
      _active();
      final raw = await storage.readBase(_scope);
      final state = RevisionReplicaLineage.decode(raw);
      final pending = await storage.readPendingWrite(_scope);
      if (pending == null) {
        _active();
        return const RevisionPendingReview(RevisionPendingStatus.none);
      }
      final intent = _Intent.decode(pending, transport);
      final graph = await transport.load(
        previouslySeen: {...state.seen, ...intent.seen},
      );
      final remote = graph[intent.revision.id];
      RevisionPendingStatus status;
      if (intent.kind == _IntentKind.epochCarry &&
          remote?.raw != intent.revision.raw) {
        status = RevisionPendingStatus.writeUnconfirmed;
      } else if (intent.kind != _IntentKind.receive &&
          intent.kind != _IntentKind.epochCarry) {
        status = remote?.raw == intent.revision.raw
            ? RevisionPendingStatus.writeVerified
            : RevisionPendingStatus.writeUnconfirmed;
      } else {
        if (remote?.raw != intent.revision.raw) return blocked;
        final local = await _snapshot();
        status =
            local.fingerprint == intent.revision.document.snapshot.fingerprint
            ? RevisionPendingStatus.receiveApplied
            : local.fingerprint == intent.local &&
                  graph.heads.length == 1 &&
                  graph.heads.single == intent.revision.id
            ? RevisionPendingStatus.receiveReady
            : RevisionPendingStatus.receiveDiverged;
      }
      if (await storage.readBase(_scope) != raw ||
          await storage.readPendingWrite(_scope) != pending) {
        return blocked;
      }
      final retry = status == RevisionPendingStatus.writeUnconfirmed
          ? await _retryTicket(raw, pending, intent, graph)
          : null;
      _active();
      return RevisionPendingReview(
        status,
        revisionId: intent.revision.id,
        retryTicket: retry,
      );
    } catch (_) {
      return blocked;
    } finally {
      _busy = false;
    }
  }

  /// Recovery is deliberately narrower than ordinary appends: same bytes,
  /// same complete observed graph, same local data, exactly current parents.
  /// No retry of receive, bootstrap, stale branches or a prior retry claim.
  Future<String?> _retryTicket(
    String? base,
    String pending,
    _Intent intent,
    SyncRevisionGraph graph,
  ) async {
    final rev = intent.revision;
    if (reviewedCreate == null ||
        intent.kind == _IntentKind.receive ||
        intent.kind == _IntentKind.bootstrap ||
        intent.encode() != pending ||
        graph[rev.id] != null ||
        graph.ids.length != intent.seen.length ||
        !graph.ids.containsAll(intent.seen) ||
        graph.heads.length != rev.parents.length ||
        !graph.heads.toSet().containsAll(rev.parents) ||
        !graph.canAppend(rev) ||
        await storage.readRevisionRetry(_scope, rev.id) != null ||
        (await _snapshot()).fingerprint != intent.local ||
        await storage.readBase(_scope) != base ||
        await storage.readPendingWrite(_scope) != pending ||
        !transport.active()) {
      return null;
    }
    return SyncRevision.digest(
      jsonEncode({
        'format': 'skolary-revision-retry-review-v1',
        'scope': _scope,
        'base': base,
        'pending': SyncRevision.digest(pending),
        'local': intent.local,
        'seen': graph.ids.toList()..sort(),
      }),
    );
  }

  /// Only called after explicit backup verification and confirmation.
  /// Even successful dispatch leaves the normal readback/import gate intact.
  Future<RevisionReplicaResult> retryPending({
    required String ticket,
    required String expectedLocalFingerprint,
  }) async {
    const blocked = RevisionReplicaResult(RevisionReplicaStatus.blocked);
    if (_busy || reviewedCreate == null) return blocked;
    _busy = true;
    try {
      _active();
      final base = await storage.readBase(_scope);
      final pending = await storage.readPendingWrite(_scope);
      if (pending == null) return blocked;
      final state = RevisionReplicaLineage.decode(base);
      final intent = _Intent.decode(pending, transport);
      final graph = await transport.load(
        previouslySeen: {...state.seen, ...intent.seen},
      );
      if (intent.local != expectedLocalFingerprint ||
          await _retryTicket(base, pending, intent, graph) != ticket) {
        return blocked;
      }
      await repository.validateBackupTables(
        intent.revision.document.snapshot.tables,
        expectedLocalFingerprint: intent.local,
      );
      _active();
      await reviewedCreate!(
        intent.revision,
        base,
        pending,
        intent.seen,
        intent.local,
        ticket,
      );
      return const RevisionReplicaResult(RevisionReplicaStatus.pending);
    } catch (_) {
      return blocked;
    } finally {
      _busy = false;
    }
  }

  /// Local UI review only. The caller must display the explicit choices
  /// and obtain confirmation. No cloud or local mutation is made here.
  Future<RevisionConflictReview?> previewConflict() async {
    if (_busy) return null;
    _busy = true;
    try {
      _active();
      final raw = await storage.readBase(_scope);
      final state = RevisionReplicaLineage.decode(raw);
      if (state.base == null ||
          await storage.readPendingWrite(_scope) != null) {
        return null;
      }
      final graph = await transport.load(previouslySeen: state.seen);
      final local = await _snapshot();
      if (graph[state.base!]?.document.snapshot.fingerprint !=
          local.fingerprint) {
        return null;
      }
      _active();
      return RevisionConflictReview.fromGraph(graph);
    } catch (_) {
      return null;
    } finally {
      _busy = false;
    }
  }

  /// Resolves only the exact reviewed heads. New local edits, new cloud
  /// heads or a pending intent invalidate the review. The previous branch
  /// files remain untouched; normal receive applies the resolved snapshot.
  Future<RevisionReplicaResult> resolveConflict({
    required String ticket,
    required Map<String, RevisionConflictChoice> choices,
  }) async {
    if (_busy) return const RevisionReplicaResult(RevisionReplicaStatus.paused);
    _busy = true;
    try {
      _active();
      final raw = await storage.readBase(_scope);
      final state = RevisionReplicaLineage.decode(raw);
      if (state.base == null ||
          await storage.readPendingWrite(_scope) != null) {
        return const RevisionReplicaResult(RevisionReplicaStatus.blocked);
      }
      final graph = await transport.load(previouslySeen: state.seen);
      final local = await _snapshot();
      final review = RevisionConflictReview.fromGraph(graph);
      if (review == null ||
          review.ticket != ticket ||
          graph[state.base!]?.document.snapshot.fingerprint !=
              local.fingerprint) {
        return const RevisionReplicaResult(RevisionReplicaStatus.conflict);
      }
      final revision = review.resolve(choices);
      return await _start(
        raw,
        state,
        graph,
        _Intent(_IntentKind.merge, revision, local.fingerprint, graph.ids),
      );
    } catch (error) {
      return RevisionReplicaResult.blocked(error);
    } finally {
      _busy = false;
    }
  }

  Future<RevisionReplicaResult> _run({required bool bootstrap}) async {
    if (_busy) return const RevisionReplicaResult(RevisionReplicaStatus.paused);
    _busy = true;
    try {
      _active();
      final raw = await storage.readBase(_scope);
      final state = RevisionReplicaLineage.decode(raw);
      final pending = await storage.readPendingWrite(_scope);
      if (pending != null) {
        if (bootstrap) {
          return const RevisionReplicaResult(RevisionReplicaStatus.pending);
        }
        final intent = _Intent.decode(pending, transport);
        return await _finish(raw, state, pending, intent);
      }
      final graph = await transport.load(previouslySeen: state.seen);
      final local = await _snapshot();
      _active();
      SyncRevision make(List<String> parents) => SyncRevision.create(
        JStudiosV080CloudDocument(
          tenantId: transport.tenantId,
          userId: transport.user,
          snapshot: local,
          writer: writer,
          writtenAt: DateTime.now().toUtc(),
        ),
        parents,
      );
      if (bootstrap) {
        if (!transport.allowsSyntheticBootstrap ||
            raw != null ||
            graph.ids.isNotEmpty ||
            local.isEmpty) {
          return const RevisionReplicaResult(RevisionReplicaStatus.blocked);
        }
        final revision = make([]);
        return await _start(
          raw,
          state,
          graph,
          _Intent(
            _IntentKind.bootstrap,
            revision,
            local.fingerprint,
            graph.ids,
          ),
        );
      }
      final plan = RevisionReplicaPlan.choose(
        graph: graph,
        local: local,
        baseId: state.base,
      );
      switch (plan.action) {
        case RevisionReplicaAction.idle:
        case RevisionReplicaAction.establishBase:
        case RevisionReplicaAction.conflict:
        case RevisionReplicaAction.blocked:
          final base = plan.action == RevisionReplicaAction.establishBase
              ? plan.parent
              : state.base;
          final next = RevisionReplicaLineage(base, graph.ids).encode();
          _active();
          if (next != raw && graph.ids.isNotEmpty) {
            await storage.replaceRevisionBase(
              _scope,
              expected: raw,
              bytes: utf8.encode(next),
            );
          }
          return RevisionReplicaResult(switch (plan.action) {
            RevisionReplicaAction.conflict => RevisionReplicaStatus.conflict,
            RevisionReplicaAction.blocked => RevisionReplicaStatus.blocked,
            _ => RevisionReplicaStatus.current,
          });
        case RevisionReplicaAction.appendLocal:
          return await _start(
            raw,
            state,
            graph,
            _Intent(
              _IntentKind.local,
              make([plan.parent!]),
              local.fingerprint,
              graph.ids,
            ),
          );
        case RevisionReplicaAction.appendMerge:
          return await _start(
            raw,
            state,
            graph,
            _Intent(
              _IntentKind.merge,
              plan.revision!,
              local.fingerprint,
              graph.ids,
            ),
          );
        case RevisionReplicaAction.receive:
          if (!mayImport()) {
            return const RevisionReplicaResult(RevisionReplicaStatus.paused);
          }
          return await _start(
            raw,
            state,
            graph,
            _Intent(
              _IntentKind.receive,
              graph[plan.parent!]!,
              local.fingerprint,
              graph.ids,
            ),
          );
      }
    } catch (error) {
      return RevisionReplicaResult.blocked(error);
    } finally {
      _busy = false;
    }
  }

  Future<RevisionReplicaResult> _start(
    String? raw,
    RevisionReplicaLineage state,
    SyncRevisionGraph graph,
    _Intent intent,
  ) async {
    if (intent.kind != _IntentKind.receive &&
        !graph.canAppend(intent.revision)) {
      return const RevisionReplicaResult(
        RevisionReplicaStatus.blocked,
        reason: RevisionReplicaBlockReason.historyCapacity,
      );
    }
    await repository.validateBackupTables(
      intent.revision.document.snapshot.tables,
      expectedLocalFingerprint: intent.local,
    );
    _active();
    if (intent.kind == _IntentKind.receive && !mayImport()) {
      return const RevisionReplicaResult(RevisionReplicaStatus.paused);
    }
    final pending = intent.encode();
    await storage.prepareRevisionIntent(
      _scope,
      expectedBase: raw,
      bytes: utf8.encode(pending),
    );
    if (intent.kind != _IntentKind.receive) {
      try {
        _active();
        await transport.create(intent.revision);
      } catch (_) {
        return const RevisionReplicaResult(RevisionReplicaStatus.pending);
      }
    }
    return _finish(raw, state, pending, intent);
  }

  Future<RevisionReplicaResult> _finish(
    String? raw,
    RevisionReplicaLineage state,
    String pending,
    _Intent intent,
  ) async {
    var imported = false;
    try {
      _active();
      final revision = intent.revision;
      final graph = await transport.load(
        previouslySeen: {...state.seen, ...intent.seen},
      );
      final remote = graph[revision.id];
      if (remote?.raw != revision.raw) {
        return const RevisionReplicaResult(RevisionReplicaStatus.pending);
      }
      String? base = state.base;
      if (intent.kind == _IntentKind.receive ||
          intent.kind == _IntentKind.epochCarry) {
        final local = await _snapshot();
        final target = revision.document.snapshot;
        if (local.fingerprint != target.fingerprint) {
          if (local.fingerprint != intent.local ||
              graph.heads.length != 1 ||
              graph.heads.single != revision.id) {
            return const RevisionReplicaResult(RevisionReplicaStatus.conflict);
          }
          if (!mayImport()) {
            return const RevisionReplicaResult(RevisionReplicaStatus.paused);
          }
          await repository.validateBackupTables(
            target.tables,
            expectedLocalFingerprint: local.fingerprint,
          );
          if (!local.isEmpty) {
            final rescue = jsonEncode({
              'fingerprint': local.fingerprint,
              'tables': local.canonicalTables,
            });
            final ref = await storage.writeBackup(
              _scope,
              'replica_receive',
              utf8.encode(rescue),
            );
            if (await storage.readBackup(_scope, ref) != rescue) {
              throw StateError('Recovery not verified.');
            }
          }
          _active();
          if (!mayImport()) {
            return const RevisionReplicaResult(RevisionReplicaStatus.paused);
          }
          await repository.importSyncTables(
            target.tables,
            expectedLocalFingerprint: local.fingerprint,
            mayImport: () => transport.active() && mayImport(),
          );
          imported = true;
        }
        if ((await _snapshot()).fingerprint != target.fingerprint) {
          return RevisionReplicaResult(
            RevisionReplicaStatus.conflict,
            imported: imported,
          );
        }
        base = revision.id;
      } else if (intent.kind == _IntentKind.local ||
          intent.kind == _IntentKind.bootstrap) {
        // The published snapshot is the exact previous local state. New
        // edits made during the upload are deliberately not imported over.
        base = revision.id;
      }
      _active();
      final next = RevisionReplicaLineage(base, graph.ids).encode();
      await storage.completeRevisionIntent(
        _scope,
        expectedBase: raw,
        expectedPending: pending,
        bytes: utf8.encode(next),
      );
      return RevisionReplicaResult(
        (intent.kind == _IntentKind.receive ||
                intent.kind == _IntentKind.epochCarry)
            ? RevisionReplicaStatus.received
            : RevisionReplicaStatus.published,
        imported: imported,
      );
    } catch (_) {
      return RevisionReplicaResult(
        RevisionReplicaStatus.pending,
        imported: imported,
      );
    }
  }
}
