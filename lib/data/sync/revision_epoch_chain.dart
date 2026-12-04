import 'dart:convert';

import '../../domain/sync/revision_epoch_seal.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/sync_revision.dart';
import 'revision_transport.dart';
import 'revision_replica_service.dart';

typedef EpochInventoryVersion = ({String item, String etag, int size});
typedef EpochInventoryReader =
    Future<Map<String, EpochInventoryVersion>> Function();
typedef EpochJournalSnapshot = ({
  String? base,
  String? pending,
  bool frozen,
  Map<String, String> artifacts,
});

/// Read-only verification result. A tail with a published seal but no root
/// is an interrupted transition, never permission to write or initialize.
final class RevisionEpochChainView {
  RevisionEpochChainView({
    required List<RevisionEpochSeal> seals,
    required this.adoptedCount,
    required this.activeRoot,
    required this.tailRoot,
    required this.tailInitialized,
    required this.activeGraph,
    required this.requestedHistory,
    required this.unconfirmedPublication,
    this.nextSealedGraph,
    this.reviewedTailGraph,
  }) : seals = List.unmodifiable(seals);

  final List<RevisionEpochSeal> seals;
  final int adoptedCount;
  final String activeRoot, tailRoot;
  final bool tailInitialized;
  final SyncRevisionGraph activeGraph;

  /// Optional exact graph from the locally adopted prefix. Never expose an
  /// unadopted future generation through this historical-read result.
  final SyncRevisionGraph? requestedHistory;
  final bool unconfirmedPublication;

  /// Read-only candidate for the next unadopted, already sealed generation.
  /// Only retained on explicit review; never used as the active graph.
  final SyncRevisionGraph? nextSealedGraph;
  final SyncRevisionGraph? reviewedTailGraph;
  bool get atVerifiedTail =>
      !unconfirmedPublication &&
      tailInitialized &&
      adoptedCount == seals.length;
}

/// Stable evidence of a changed sealed predecessor, distinct from a network
/// error or a transient inventory race. The verifier itself stays read-only.
final class RevisionEpochDrift extends StateError {
  RevisionEpochDrift(this.seal) : super('Confirmed sealed predecessor drift.');
  final RevisionEpochSeal seal;
}

/// A previously adopted seal is absent from two complete inventories and
/// a repeated direct read. This is not an unconfirmed first publication.
final class RevisionEpochMissingHistoricalSeal extends StateError {
  RevisionEpochMissingHistoricalSeal(this.predecessor, this.sealId)
    : super('Confirmed missing adopted epoch seal.');
  final String predecessor, sealId;
}

enum _AdoptionKind { settled, receive, carry, bridge, multiCarry }

final class _Adoption {
  _Adoption(this.kind, this.old, this.entry);
  final _AdoptionKind kind;
  final RevisionReplicaLineage old, entry;

  static _Adoption decode(String raw, RevisionEpochSeal seal) {
    final v = jsonDecode(raw);
    if (v is! Map<String, dynamic> ||
        v.length != 4 ||
        v['seal'] != seal.id ||
        v['oldBase'] is! String ||
        v['newBase'] is! String ||
        jsonEncode(v) != raw) {
      throw StateError('Invalid epoch adoption receipt.');
    }
    final kind = switch (v['format']) {
      'skolary-epoch-adoption-v1' => _AdoptionKind.settled,
      'skolary-epoch-receive-adoption-v1' => _AdoptionKind.receive,
      'skolary-epoch-carry-adoption-v1' => _AdoptionKind.carry,
      'skolary-epoch-bridge-adoption-v1' => _AdoptionKind.bridge,
      'skolary-epoch-multicarry-adoption-v1' => _AdoptionKind.multiCarry,
      _ => throw StateError('Unknown epoch adoption receipt.'),
    };
    return _Adoption(
      kind,
      RevisionReplicaLineage.decode(v['oldBase'] as String),
      RevisionReplicaLineage.decode(v['newBase'] as String),
    );
  }
}

/// Bounded, iterative, read-only chain verifier. The origin transport must
/// be the verified migration/genesis anchor guard. The inventory reader
/// must return a complete pinned AppRoot listing, not a filtered search.
/// No receipt is created or modified by this verifier; no write path or
/// account feature flag is enabled here.
final class RevisionEpochChain {
  RevisionEpochChain({
    required this.origin,
    required this.originRoot,
    required this.cloud,
    required this.archive,
    required this.readInventory,
    required this.originPrefix,
    required this.epochPrefix,
    required this.archivePrefix,
    this.matchArchiveRevision,
  });

  // Two rotations (three generations) are deliberately bounded. Larger
  // histories need a separate capacity/retention design. Never delete files.
  static const maxTransitions = 2;
  static const maxInventoryItems = 6400;
  final RevisionTransport origin;
  final String originRoot, originPrefix, epochPrefix, archivePrefix;
  final RevisionEpochCloud cloud;
  final RevisionArchiveCloud archive;
  final EpochInventoryReader readInventory;
  final Future<bool> Function(SyncRevision, EpochInventoryVersion)?
  matchArchiveRevision;

  Future<bool> _matchesArchive(
    SyncRevision revision,
    Map<String, EpochInventoryVersion> listing,
  ) async {
    final name = '${archivePrefix}revision-${revision.id}.json';
    final version = listing[name];
    if (version == null || version.size != revision.byteLength) return false;
    final match = matchArchiveRevision;
    return match == null
        ? (await archive.readArchivedRevision(revision.id))?.raw == revision.raw
        : await match(revision, version);
  }

  Future<void> _verifyArchiveCopies(
    SyncRevisionGraph graph,
    Map<String, int> sizes,
    Map<String, EpochInventoryVersion> listing,
  ) async {
    // Limit parallel reads and wait for the entire batch before returning
    // even on failure. No background requests or writes are launched.
    const batchSize = 8;
    final ids = sizes.keys.toList(growable: false);
    for (final id in ids) {
      _size(listing, '${archivePrefix}revision-$id.json', sizes[id]!);
    }
    for (var start = 0; start < ids.length; start += batchSize) {
      _active();
      final end = start + batchSize < ids.length
          ? start + batchSize
          : ids.length;
      final results = await Future.wait([
        for (final id in ids.getRange(start, end))
          _matchesArchive(graph[id]!, listing),
      ]);
      _active();
      if (results.any((ok) => !ok)) {
        throw StateError('Epoch archive revision changed.');
      }
    }
  }

  void _active() {
    if (!origin.active()) throw StateError('Epoch chain session ended.');
  }

  static bool _same<T>(Set<T> a, Set<T> b) =>
      a.length == b.length && a.containsAll(b);

  static void _lineage(
    RevisionReplicaLineage lineage,
    String root,
    Set<String> ids,
  ) {
    if (!lineage.seen.contains(root) || !ids.containsAll(lineage.seen)) {
      throw StateError('Epoch lineage does not belong to generation.');
    }
  }

  void _size(
    Map<String, EpochInventoryVersion> listing,
    String name,
    int bytes,
  ) {
    if (listing[name]?.size != bytes) {
      throw StateError('Epoch inventory entry missing or changed.');
    }
  }

  /// Verify the entire atomic local journal, not just the current receipt.
  /// Attempts are uncertainty evidence: a missing or competing seal is not
  /// permission to reopen its predecessor. A blocked marker is sticky.
  /// This remains read-only, including when a root attempt is unconfirmed.
  Future<RevisionEpochChainView> verifyJournal(
    EpochJournalSnapshot state, {
    void Function(RevisionEpochSeal)? onSealRead,
    String? historicalRoot,
    RevisionEpochSeal? publicationReview,
    bool reviewIntermediate = false,
  }) async {
    if (state.frozen || state.base == null || state.artifacts.length > 128) {
      throw StateError('Epoch journal unavailable or frozen.');
    }
    final key = RegExp(
      r'^epoch_(adopt|observed|blocked|seal|root)_([a-f0-9]{64})$',
    );
    final hash = RegExp(r'^[a-f0-9]{64}$');
    final receipts = <String, String>{};
    final seals = <String, String>{};
    for (final entry in state.artifacts.entries) {
      final match = key.firstMatch(entry.key);
      if (match == null) throw StateError('Unknown epoch journal artifact.');
      final kind = match[1]!, root = match[2]!;
      if (kind == 'blocked') throw StateError('Previously blocked epoch.');
      if (kind == 'adopt') {
        final receipt = jsonDecode(entry.value);
        if (receipt is! Map<String, dynamic> ||
            receipt['seal'] is! String ||
            !hash.hasMatch(receipt['seal'] as String) ||
            jsonEncode(receipt) != entry.value) {
          throw StateError('Invalid adoption marker.');
        }
        final id = receipt['seal'] as String;
        if (seals[root] != null && seals[root] != id) {
          throw StateError('Conflicting adoption marker.');
        }
        seals[root] = id;
        receipts[root] = entry.value;
        continue;
      }
      final prefix = kind == 'observed'
          ? 'skolary-epoch-fence-v1:observed:'
          : 'skolary-epoch-attempt-v1:$kind:';
      if (!entry.value.startsWith(prefix)) {
        throw StateError('Invalid epoch journal marker.');
      }
      final id = entry.value.substring(prefix.length);
      if (!hash.hasMatch(id) || (seals[root] != null && seals[root] != id)) {
        throw StateError('Conflicting epoch journal evidence.');
      }
      seals[root] = id;
    }
    // A one-shot attempt may be inspected before dispatch, only within the
    // exact reviewed publication. It remains fenced for ordinary replication.
    final permitRoot = publicationReview?.predecessor;
    final permitId = publicationReview?.id;
    final permit =
        publicationReview != null &&
        historicalRoot == permitRoot &&
        state.pending == null &&
        state.artifacts['epoch_seal_$permitRoot'] ==
            'skolary-epoch-attempt-v1:seal:$permitId' &&
        state.artifacts['epoch_observed_$permitRoot'] == null &&
        state.artifacts['epoch_root_$permitRoot'] == null &&
        !receipts.containsKey(permitRoot);
    return verify(
      receipts: receipts,
      observedSeals: seals,
      current: RevisionReplicaLineage.decode(state.base),
      hasPending: state.pending != null,
      journalPending: state.pending,
      onSealRead: onSealRead,
      historicalRoot: historicalRoot,
      unconfirmedReview: permit ? publicationReview : null,
      reviewIntermediate: reviewIntermediate,
    );
  }

  static bool sameJournal(EpochJournalSnapshot a, EpochJournalSnapshot b) =>
      a.base == b.base &&
      a.pending == b.pending &&
      a.frozen == b.frozen &&
      a.artifacts.length == b.artifacts.length &&
      a.artifacts.entries.every((e) => b.artifacts[e.key] == e.value);

  Future<RevisionEpochChainView> verify({
    required Map<String, String> receipts,
    required Map<String, String> observedSeals,
    required RevisionReplicaLineage current,
    required bool hasPending,
    String? journalPending,
    void Function(RevisionEpochSeal)? onSealRead,
    String? historicalRoot,
    RevisionEpochSeal? unconfirmedReview,
    bool reviewIntermediate = false,
  }) async {
    void report(RevisionEpochSeal seal, String predecessor) {
      if (seal.predecessor != predecessor ||
          seal.tenant != origin.tenantId ||
          seal.user != origin.user) {
        throw StateError('Foreign epoch seal.');
      }
      onSealRead?.call(seal);
    }

    _active();
    final listing = Map<String, EpochInventoryVersion>.of(
      await readInventory(),
    );
    if (listing.length > maxInventoryItems ||
        listing.keys.map((n) => n.toLowerCase()).toSet().length !=
            listing.length ||
        listing.values.any(
          (v) => v.item.isEmpty || v.etag.isEmpty || v.size < 0,
        ) ||
        listing.values.map((v) => v.item).toSet().length != listing.length) {
      throw StateError('Invalid epoch inventory.');
    }
    final expectedNames = <String>{};
    final seals = <RevisionEpochSeal>[];
    final usedReceipts = <String>{};
    final roots = <String>{originRoot};
    var root = originRoot;
    var graph = await origin.load();
    if (graph[root]?.parents.isEmpty != true) {
      throw StateError('Invalid original epoch root.');
    }
    final originalNames = {for (final id in graph.ids) '$originPrefix$id.json'};
    if (!_same(
      originalNames,
      listing.keys
          .where((n) => n.toLowerCase().startsWith(originPrefix.toLowerCase()))
          .toSet(),
    )) {
      throw StateError('Original generation inventory mismatch.');
    }
    for (final id in graph.ids) {
      _size(listing, '$originPrefix$id.json', graph[id]!.byteLength);
    }

    var activeRoot = root;
    var activeGraph = graph;
    // Keep at most one explicitly requested historical graph, not an
    // unbounded collection of all generations.
    SyncRevisionGraph? requestedHistory = historicalRoot == root ? graph : null;
    SyncRevisionGraph? nextCandidate;
    var gap = false, initialized = true, unconfirmed = false;
    _Adoption? previous;
    while (true) {
      _active();
      final seal = await cloud.readEpochSeal(root);
      if (seal == null) {
        final known = observedSeals[root];
        if (known != null) {
          final approved = unconfirmedReview;
          if (approved != null &&
              approved.predecessor == root &&
              approved.id == known &&
              root == activeRoot &&
              !gap &&
              seals.length < maxTransitions &&
              !hasPending &&
              current.base == approved.checkpoint.head &&
              _same(current.seen, graph.ids) &&
              !listing.containsKey('${epochPrefix}seal-$root.json') &&
              RevisionEpochSeal.prepare(approved.checkpoint, graph).encode() ==
                  approved.encode()) {
            final cp = approved.checkpoint;
            _size(
              listing,
              '${archivePrefix}index-${cp.id}.json',
              utf8.encode(cp.encode()).length,
            );
            if ((await archive.readArchivedIndex(cp.id))?.encode() !=
                cp.encode()) {
              throw StateError('Reviewed archive index missing.');
            }
            await _verifyArchiveCopies(graph, cp.sizes, listing);
            unconfirmed = true;
            break;
          }
          if (receipts.containsKey(root) &&
              !listing.containsKey('${epochPrefix}seal-$root.json')) {
            final fresh = await readInventory();
            if (fresh.length == listing.length &&
                listing.entries.every((e) => fresh[e.key] == e.value) &&
                await cloud.readEpochSeal(root) == null) {
              _active();
              throw RevisionEpochMissingHistoricalSeal(root, known);
            }
          }
          throw StateError('Previously observed epoch seal missing.');
        }
        break;
      }
      report(seal, root);
      if (seals.length >= maxTransitions ||
          !roots.add(seal.successorRoot) ||
          (observedSeals.containsKey(root) && observedSeals[root] != seal.id)) {
        throw StateError('Invalid or excessive epoch chain.');
      }
      final sealName = '${epochPrefix}seal-$root.json';
      expectedNames.add(sealName);
      _size(listing, sealName, utf8.encode(seal.encode()).length);
      final checkpoint = seal.checkpoint;
      final predecessorReview = EpochPredecessorReview.inspect(seal, graph);
      if (predecessorReview.status != EpochPredecessorStatus.exact) {
        // Only classify a complete, stable, actually observed late graph as
        // permanent drift. A failed request or moving listing is not proof.
        if (predecessorReview.status == EpochPredecessorStatus.lateChanges &&
            (await cloud.readEpochSeal(root))?.encode() == seal.encode()) {
          final fresh = await readInventory();
          if (fresh.length == listing.length &&
              listing.entries.every((e) => fresh[e.key] == e.value)) {
            _active();
            throw RevisionEpochDrift(seal);
          }
        }
        throw StateError('Epoch predecessor changed.');
      }
      final indexName = '${archivePrefix}index-${checkpoint.id}.json';
      _size(listing, indexName, utf8.encode(checkpoint.encode()).length);
      if ((await archive.readArchivedIndex(checkpoint.id))?.encode() !=
          checkpoint.encode()) {
        throw StateError('Epoch archive index missing.');
      }
      // Exact byte comparison with the already verified live predecessor
      // avoids holding a second full archived graph in memory.
      await _verifyArchiveCopies(graph, checkpoint.sizes, listing);
      if ((await archive.readArchivedIndex(checkpoint.id))?.encode() !=
          checkpoint.encode()) {
        throw StateError('Epoch archive index changed.');
      }
      final verifiedRoot = RevisionEpochSeal.deriveRoot(
        checkpoint,
        graph[checkpoint.head]!,
      );
      if (verifiedRoot.id != seal.successorRoot) {
        throw StateError('Epoch root digest mismatch.');
      }
      final next = await cloud.loadSuccessor(seal);
      for (final id in next.ids) {
        final name = '$epochPrefix${seal.successorRoot}-revision-$id.json';
        expectedNames.add(name);
        _size(listing, name, next[id]!.byteLength);
      }
      initialized = next.ids.isNotEmpty;
      if (initialized && next[verifiedRoot.id]?.raw != verifiedRoot.raw) {
        throw StateError('Foreign successor root.');
      }

      final raw = receipts[root];
      if (raw != null) {
        if (gap || !initialized) throw StateError('Epoch receipt gap.');
        final receipt = _Adoption.decode(raw, seal);
        _lineage(receipt.old, root, graph.ids);
        _lineage(receipt.entry, seal.successorRoot, next.ids);
        final prior = previous;
        if (prior != null &&
            (!receipt.old.seen.containsAll(prior.entry.seen) ||
                ((prior.kind == _AdoptionKind.carry ||
                        prior.entry.base != null) &&
                    receipt.old.base == null) ||
                (prior.entry.base != null &&
                    receipt.old.base != null &&
                    !graph
                        .ancestors(receipt.old.base!)
                        .contains(prior.entry.base)))) {
          throw StateError('Epoch receipt prefix regressed.');
        }
        final valid = switch (receipt.kind) {
          _AdoptionKind.receive =>
            receipt.old.base == null &&
                receipt.entry.base == null &&
                _same(receipt.old.seen, graph.ids),
          _AdoptionKind.settled =>
            receipt.old.base != null && receipt.entry.base != null,
          _AdoptionKind.carry =>
            receipt.old.base != null && receipt.entry.base == null,
          _AdoptionKind.bridge =>
            prior == null &&
                receipt.old.base != null &&
                receipt.entry.base == null,
          _AdoptionKind.multiCarry =>
            prior?.kind == _AdoptionKind.bridge &&
                receipt.old.base == null &&
                receipt.entry.base == null &&
                _same(receipt.old.seen, graph.ids) &&
                _same(prior!.entry.seen, graph.ids),
        };
        if (!valid ||
            (prior?.kind == _AdoptionKind.bridge &&
                receipt.kind != _AdoptionKind.multiCarry)) {
          throw StateError('Invalid epoch adoption state.');
        }
        usedReceipts.add(root);
        previous = receipt;
        activeRoot = seal.successorRoot;
        activeGraph = next;
        if (historicalRoot == activeRoot) requestedHistory = next;
      } else {
        if (!gap && initialized && reviewIntermediate) nextCandidate = next;
        gap = true;
      }
      seals.add(seal);
      root = seal.successorRoot;
      graph = next;
      if (!initialized) break;
    }

    if (!_same(usedReceipts, receipts.keys.toSet()) ||
        !seals
            .map((s) => s.predecessor)
            .toSet()
            .containsAll(
              observedSeals.keys.where((id) => !unconfirmed || id != root),
            ) ||
        !_same(
          expectedNames,
          listing.keys
              .where(
                (n) => n.toLowerCase().startsWith(epochPrefix.toLowerCase()),
              )
              .toSet(),
        )) {
      throw StateError('Orphan or missing epoch evidence.');
    }
    if (historicalRoot != null && requestedHistory == null) {
      throw StateError('Requested history is outside the adopted prefix.');
    }
    _lineage(current, activeRoot, activeGraph.ids);
    final prior = previous;
    if (prior?.kind == _AdoptionKind.bridge) {
      throw StateError('Incomplete multi-hop adoption.');
    }
    if (prior != null &&
        (!current.seen.containsAll(prior.entry.seen) ||
            (prior.entry.base != null &&
                (current.base == null ||
                    !activeGraph
                        .ancestors(current.base!)
                        .contains(prior.entry.base))) ||
            ((prior.kind == _AdoptionKind.carry ||
                    prior.kind == _AdoptionKind.multiCarry) &&
                current.base == null &&
                !hasPending))) {
      throw StateError('Current epoch lineage regressed.');
    }

    if (journalPending != null) {
      RevisionReplicaService.verifyEpochJournalIntent(
        raw: journalPending,
        scope: origin,
        graph: activeGraph,
        lineage: current,
        awaitingCarry:
            (prior?.kind == _AdoptionKind.carry ||
                prior?.kind == _AdoptionKind.multiCarry) &&
            current.base == null,
      );
    }

    // Recheck the exact seal slots and complete metadata inventory before
    // returning. This is not a distributed lock or folder-wide CAS.
    for (final seal in seals) {
      _active();
      if ((await cloud.readEpochSeal(seal.predecessor))?.encode() !=
          seal.encode()) {
        throw StateError('Epoch seal changed during verification.');
      }
    }
    final tailSeal = await cloud.readEpochSeal(root);
    if (tailSeal != null) {
      report(tailSeal, root);
      throw StateError('Epoch tail changed during verification.');
    }
    final fresh = await readInventory();
    if (fresh.length != listing.length ||
        !listing.entries.every((e) => fresh[e.key] == e.value)) {
      throw StateError('Epoch inventory changed during verification.');
    }
    _active();
    return RevisionEpochChainView(
      seals: seals,
      adoptedCount: usedReceipts.length,
      activeRoot: activeRoot,
      tailRoot: root,
      tailInitialized: initialized,
      activeGraph: activeGraph,
      requestedHistory: requestedHistory,
      unconfirmedPublication: unconfirmed,
      nextSealedGraph: seals.length > usedReceipts.length + 1
          ? nextCandidate
          : null,
      reviewedTailGraph:
          reviewIntermediate &&
              nextCandidate != null &&
              initialized &&
              seals.length > usedReceipts.length + 1
          ? graph
          : null,
    );
  }
}
