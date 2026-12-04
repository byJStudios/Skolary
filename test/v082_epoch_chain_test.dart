import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/sync/revision_epoch_chain.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/domain/sync/revision_epoch_seal.dart';
import 'package:schul_manager_2/domain/sync/revision_genesis_anchor.dart';
import 'package:schul_manager_2/domain/sync/revision_history_checkpoint.dart';
import 'package:schul_manager_2/domain/sync/revision_replica_lineage.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

import 'support/revision_probe_cloud.dart';

const nonce = 'b234567890abcdef1234567890abcde1';
const epochPrefix = 'skolary-epoch-probe-$nonce-';

void main() {
  late RevisionProbeCloud fixture;
  late RevisionProbeTransport transport;
  late SyncRevision original, firstRoot, firstHead, secondRoot, secondHead;
  late RevisionEpochSeal first, second;
  late bool active;

  SyncRevision revision(String writer, List<String> parents) =>
      SyncRevision.create(
        JStudiosV080CloudDocument(
          tenantId: transport.tenantId,
          userId: transport.user,
          snapshot: JStudiosV080Snapshot(
            tables: {
              for (final key in JStudiosV080SafeMerger.keys.keys) key: [],
            },
          ),
          writer: writer,
          writtenAt: DateTime.utc(2026),
        ),
        parents,
      );

  String sealName(RevisionEpochSeal seal) =>
      '${epochPrefix}seal-${seal.predecessor}.json';
  String revisionName(RevisionEpochSeal seal, String id) =>
      '$epochPrefix${seal.successorRoot}-revision-$id.json';

  Future<RevisionEpochSeal> rotate(SyncRevisionGraph graph) async {
    final head = graph[graph.heads.single]!;
    final root = graph.ids.singleWhere((id) => graph[id]!.parents.isEmpty);
    final raw = jsonEncode({
      'format': 'skolary-history-checkpoint-v1',
      'tenant': transport.tenantId,
      'user': transport.user,
      'root': root,
      'head': head.id,
      'fingerprint': head.document.snapshot.fingerprint,
      'sizes': {
        for (final id in (graph.ids.toList()..sort()))
          id: graph[id]!.byteLength,
      },
    });
    final checkpoint = RevisionHistoryCheckpoint.decode(
      raw,
      tenant: transport.tenantId,
      user: transport.user,
      expectedId: SyncRevision.digest(raw),
    );
    for (final id in graph.ids) {
      await transport.createArchivedRevision(graph[id]!);
    }
    await transport.createArchivedIndex(checkpoint);
    final seal = RevisionEpochSeal.prepare(checkpoint, graph);
    await transport.createEpochSeal(seal);
    await transport.createSuccessor(
      seal,
      RevisionEpochSeal.deriveRoot(checkpoint, head),
    );
    return seal;
  }

  Map<String, EpochInventoryVersion> listing() => {
    for (final e in fixture.files.entries)
      e.key: (
        item: e.key,
        etag: SyncRevision.digest(e.value),
        size: utf8.encode(e.value).length,
      ),
  };

  RevisionEpochChain chain({EpochInventoryReader? inventory}) =>
      RevisionEpochChain(
        origin: transport,
        originRoot: original.id,
        cloud: transport,
        archive: transport,
        readInventory: inventory ?? transport.readCompleteInventory,
        originPrefix: fixture.prefix,
        epochPrefix: epochPrefix,
        archivePrefix: fixture.archivePrefix,
        matchArchiveRevision: inventory == null
            ? transport.matchesArchivedRevision
            : null,
      );

  RevisionReplicaLineage lineage(String? base, List<SyncRevision> seen) =>
      RevisionReplicaLineage(base, seen.map((r) => r.id));
  String receipt(
    RevisionEpochSeal seal,
    RevisionReplicaLineage old,
    RevisionReplicaLineage entry, {
    String format = 'skolary-epoch-adoption-v1',
  }) => jsonEncode({
    'format': format,
    'seal': seal.id,
    'oldBase': old.encode(),
    'newBase': entry.encode(),
  });

  Map<String, String> settled() => {
    original.id: receipt(
      first,
      lineage(original.id, [original]),
      lineage(firstRoot.id, [firstRoot]),
    ),
    firstRoot.id: receipt(
      second,
      lineage(firstHead.id, [firstRoot, firstHead]),
      lineage(secondRoot.id, [secondRoot]),
    ),
  };

  Future<RevisionEpochChainView> verify({
    Map<String, String>? receipts,
    Map<String, String> observed = const {},
    RevisionReplicaLineage? current,
    bool hasPending = false,
    EpochInventoryReader? inventory,
  }) => chain(inventory: inventory).verify(
    receipts: receipts ?? settled(),
    observedSeals: observed,
    current: current ?? lineage(secondHead.id, [secondRoot, secondHead]),
    hasPending: hasPending,
  );

  setUp(() async {
    active = true;
    fixture = RevisionProbeCloud(nonce, genesisMode: true);
    transport = RevisionProbeTransport(
      nonce: nonce,
      client: fixture.client,
      token: 'synthetic-revision-token',
      active: () => active,
    );
    original = revision('original', []);
    await transport.create(original);
    first = await rotate(await transport.load());
    firstRoot = (await transport.loadSuccessor(first))[first.successorRoot]!;
    firstHead = revision('first-head', [firstRoot.id]);
    await transport.createSuccessor(first, firstHead);
    second = await rotate(await transport.loadSuccessor(first));
    secondRoot = (await transport.loadSuccessor(second))[second.successorRoot]!;
    secondHead = revision('second-head', [secondRoot.id]);
    await transport.createSuccessor(second, secondHead);
  });
  tearDown(() => fixture.client.close());

  test(
    'warm two-generation cache avoids repeat revision and archive downloads',
    () async {
      transport.clearCache();
      await verify();
      final archiveNames = [
        for (final id in [original.id, firstRoot.id, firstHead.id])
          '${fixture.archivePrefix}revision-$id.json',
      ];
      final names = [
        ...archiveNames,
        fixture.name(original.id),
        revisionName(first, firstRoot.id),
        revisionName(first, firstHead.id),
        revisionName(second, secondRoot.id),
        revisionName(second, secondHead.id),
      ];
      final cold = {
        for (final name in names) name: fixture.downloadsByFile[name],
      };
      final requests = fixture.requests;
      expect(cold.values, everyElement(isNotNull));
      await verify();
      expect({
        for (final name in names) name: fixture.downloadsByFile[name],
      }, cold);
      expect(
        fixture.requests,
        greaterThan(requests),
      ); // fresh metadata still required
      fixture.changeMetadata = true;
      await verify();
      for (final name in names) {
        expect(fixture.downloadsByFile[name], greaterThan(cold[name]!));
      }
      fixture.changeMetadata = false;
      final changed = archiveNames.first;
      fixture.files[changed] = fixture.files[changed]!.replaceFirst(
        'original',
        'altered!',
      );
      await expectLater(verify(), throwsStateError);
    },
  );

  test('large two-rotation history retains bounded caches and fresh metadata', () async {
    fixture.files.clear();
    fixture.listingPageSize = 200;
    transport.clearCache();
    // Build synthetic immutable objects directly, not thousands of HTTP PUTs.
    List<SyncRevision> history(SyncRevision root, String tag, int count) {
      final result = [root];
      while (result.length < count) {
        result.add(revision('$tag-${result.length}', [result.last.id]));
      }
      return result;
    }

    RevisionEpochSeal sealHistory(List<SyncRevision> nodes, String prefix) {
      final graph = SyncRevisionGraph(
        nodes,
        tenant: transport.tenantId,
        user: transport.user,
      );
      final root = nodes.first, head = nodes.last;
      final sizes = {for (final n in nodes) n.id: n.byteLength};
      final raw = jsonEncode({
        'format': 'skolary-history-checkpoint-v1',
        'tenant': transport.tenantId,
        'user': transport.user,
        'root': root.id,
        'head': head.id,
        'fingerprint': head.document.snapshot.fingerprint,
        'sizes': {
          for (final id in (sizes.keys.toList()..sort())) id: sizes[id],
        },
      });
      final cp = RevisionHistoryCheckpoint.decode(
        raw,
        tenant: transport.tenantId,
        user: transport.user,
        expectedId: SyncRevision.digest(raw),
      );
      final seal = RevisionEpochSeal.prepare(cp, graph);
      for (final node in nodes) {
        fixture.files['$prefix${node.id}.json'] = node.raw;
        fixture.files['${fixture.archivePrefix}revision-${node.id}.json'] =
            node.raw;
      }
      fixture.files['${fixture.archivePrefix}index-${cp.id}.json'] = cp
          .encode();
      fixture.files[sealName(seal)] = seal.encode();
      return seal;
    }

    final a = history(original, 'large-origin', 512);
    final one = sealHistory(a, fixture.prefix);
    final b = history(
      RevisionEpochSeal.deriveRoot(one.checkpoint, a.last),
      'large-middle',
      512,
    );
    final two = sealHistory(b, '$epochPrefix${one.successorRoot}-revision-');
    final c = history(
      RevisionEpochSeal.deriveRoot(two.checkpoint, b.last),
      'large-tail',
      512,
    );
    for (final node in c) {
      fixture.files[revisionName(two, node.id)] = node.raw;
    }
    final receipts = {
      a.first.id: receipt(
        one,
        lineage(a.last.id, a),
        lineage(b.first.id, [b.first]),
      ),
      b.first.id: receipt(
        two,
        lineage(b.last.id, b),
        lineage(c.first.id, [c.first]),
      ),
    };
    final coldBefore = fixture.downloads;
    final coldRequestsBefore = fixture.requests;
    final start = Stopwatch()..start();
    expect(
      (await verify(
        receipts: receipts,
        current: lineage(c.last.id, c),
      )).atVerifiedTail,
      isTrue,
    );
    final cold = fixture.downloads - coldBefore;
    final coldMs = start.elapsedMilliseconds;
    final coldRequests = fixture.requests - coldRequestsBefore;
    final warmBefore = fixture.downloads;
    final warmRequestsBefore = fixture.requests;
    start.reset();
    expect(
      (await verify(
        receipts: receipts,
        current: lineage(c.last.id, c),
      )).atVerifiedTail,
      isTrue,
    );
    final warm = fixture.downloads - warmBefore;
    final warmMs = start.elapsedMilliseconds;
    final warmRequests = fixture.requests - warmRequestsBefore;
    expect(warmRequests, lessThan(1400));
    // 1,536 live revisions + 1,024 archive revisions on cold scan.
    // Seals and index bytes are still read each time.
    expect(cold, greaterThanOrEqualTo(2560));
    expect(warm, lessThan(30));
    expect(fixture.files.length, 2564);
    // ignore: avoid_print
    print(
      'CAPACITY_FIXTURE objects=${fixture.files.length} cold_downloads=$cold warm_downloads=$warm cold_requests=$coldRequests warm_requests=$warmRequests cold_ms=$coldMs warm_ms=$warmMs',
    );
    transport.clearCache();
    final before = fixture.downloads;
    expect(
      (await verify(
        receipts: receipts,
        current: lineage(c.last.id, c),
      )).atVerifiedTail,
      isTrue,
    );
    expect(fixture.downloads - before, greaterThanOrEqualTo(2560));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'two exact sealed transitions, continuous local receipts, read-only',
    () async {
      final before = Map.of(fixture.files);
      final attempts = Map.of(fixture.attempts);
      final view = await verify(
        observed: {original.id: first.id, firstRoot.id: second.id},
      );
      expect(view.seals.map((s) => s.id), [first.id, second.id]);
      expect(view.adoptedCount, 2);
      expect(view.atVerifiedTail, isTrue);
      expect(view.activeRoot, secondRoot.id);
      expect(fixture.files, before);
      expect(fixture.attempts, attempts);
    },
  );

  test(
    'reviewed absent seal attempt allows only historical inspection',
    () async {
      fixture.files.remove(sealName(second));
      fixture.files.remove(revisionName(second, secondRoot.id));
      fixture.files.remove(revisionName(second, secondHead.id));
      final artifacts = {
        'epoch_adopt_${original.id}': settled()[original.id]!,
        'epoch_seal_${firstRoot.id}':
            'skolary-epoch-attempt-v1:seal:${second.id}',
      };
      final state = (
        base: lineage(firstHead.id, [firstRoot, firstHead]).encode(),
        pending: null as String?,
        frozen: false,
        artifacts: artifacts,
      );
      await expectLater(chain().verifyJournal(state), throwsStateError);
      final view = await chain().verifyJournal(
        state,
        historicalRoot: firstRoot.id,
        publicationReview: second,
      );
      expect(view.unconfirmedPublication, isTrue);
      expect(view.atVerifiedTail, isFalse);
      expect(view.requestedHistory!.ids, {firstRoot.id, firstHead.id});
      await expectLater(
        chain().verifyJournal(
          state,
          historicalRoot: firstRoot.id,
          publicationReview: first,
        ),
        throwsStateError,
      );
      await expectLater(
        chain().verifyJournal(
          (
            base: state.base,
            pending: state.pending,
            frozen: false,
            artifacts: {
              ...artifacts,
              'epoch_observed_${firstRoot.id}':
                  'skolary-epoch-fence-v1:observed:${second.id}',
            },
          ),
          historicalRoot: firstRoot.id,
          publicationReview: second,
        ),
        throwsStateError,
      );
      fixture.files.remove(
        '${fixture.archivePrefix}index-${second.checkpoint.id}.json',
      );
      await expectLater(
        chain().verifyJournal(
          state,
          historicalRoot: firstRoot.id,
          publicationReview: second,
        ),
        throwsStateError,
      );
    },
  );

  test('verified historical reader retains only adopted generations', () async {
    final artifacts = {
      for (final e in settled().entries) 'epoch_adopt_${e.key}': e.value,
    };
    final state = (
      base: lineage(secondHead.id, [secondRoot, secondHead]).encode(),
      pending: null as String?,
      frozen: false,
      artifacts: artifacts,
    );
    final view = await chain().verifyJournal(
      state,
      historicalRoot: firstRoot.id,
    );
    expect(view.requestedHistory!.ids, {firstRoot.id, firstHead.id});
    expect(view.activeGraph.ids, {secondRoot.id, secondHead.id});
    final cp = RevisionCheckpointReview.inspectVerifiedRoot(
      verifiedRoot: view.activeGraph[view.activeRoot]!,
      graph: view.activeGraph,
      lineage: lineage(secondHead.id, [secondRoot, secondHead]),
      local: secondHead.document.snapshot,
      hasPending: false,
    );
    expect(cp.status, RevisionCheckpointStatus.ready);
    expect(cp.checkpoint!.root, secondRoot.id);
    expect(
      RevisionCheckpointReview.inspectVerifiedRoot(
        verifiedRoot: firstRoot,
        graph: view.activeGraph,
        lineage: lineage(secondHead.id, [secondRoot, secondHead]),
        local: secondHead.document.snapshot,
        hasPending: false,
      ).status,
      RevisionCheckpointStatus.blocked,
    );
    final earlier = (
      base: lineage(firstHead.id, [firstRoot, firstHead]).encode(),
      pending: null as String?,
      frozen: false,
      artifacts: Map.of(artifacts)..remove('epoch_adopt_${firstRoot.id}'),
    );
    await expectLater(
      chain().verifyJournal(earlier, historicalRoot: secondRoot.id),
      throwsStateError,
    );
  });

  test(
    'old device discovers two transitions without adopting either',
    () async {
      final view = await verify(
        receipts: {},
        current: lineage(original.id, [original]),
      );
      expect(view.adoptedCount, 0);
      expect(view.activeRoot, original.id);
      expect(view.tailRoot, secondRoot.id);
      expect(view.atVerifiedTail, isFalse);
    },
  );

  test('fresh receive-only device can verify a two-receipt prefix', () async {
    final view = await verify(
      receipts: {
        original.id: receipt(
          first,
          lineage(null, [original]),
          lineage(null, [firstRoot]),
          format: 'skolary-epoch-receive-adoption-v1',
        ),
        firstRoot.id: receipt(
          second,
          lineage(null, [firstRoot, firstHead]),
          lineage(null, [secondRoot]),
          format: 'skolary-epoch-receive-adoption-v1',
        ),
      },
      current: lineage(null, [secondRoot, secondHead]),
    );
    expect(view.atVerifiedTail, isTrue);
  });

  test(
    'missing historical receipt and lineage from wrong generation refuse',
    () async {
      final receipts = settled()..remove(original.id);
      await expectLater(verify(receipts: receipts), throwsStateError);
      await expectLater(
        verify(current: lineage(firstHead.id, [firstRoot, firstHead])),
        throwsStateError,
      );
    },
  );

  test('entry observed set must survive into following receipt', () async {
    final receipts = settled();
    receipts[original.id] = receipt(
      first,
      lineage(original.id, [original]),
      lineage(firstHead.id, [firstRoot, firstHead]),
    );
    receipts[firstRoot.id] = receipt(
      second,
      lineage(firstRoot.id, [firstRoot]),
      lineage(secondRoot.id, [secondRoot]),
    );
    await expectLater(verify(receipts: receipts), throwsStateError);
  });

  test(
    'unapplied carry requires durable pending intent or applied base',
    () async {
      final receipts = settled();
      receipts[firstRoot.id] = receipt(
        second,
        lineage(firstHead.id, [firstRoot, firstHead]),
        lineage(null, [secondRoot]),
        format: 'skolary-epoch-carry-adoption-v1',
      );
      final current = lineage(null, [secondRoot, secondHead]);
      await expectLater(
        verify(receipts: receipts, current: current),
        throwsStateError,
      );
      expect(
        (await verify(
          receipts: receipts,
          current: current,
          hasPending: true,
        )).atVerifiedTail,
        isTrue,
      );
    },
  );

  test(
    'uninitialized sealed tail stays blocked and cannot have receipt',
    () async {
      fixture.files.remove(revisionName(second, secondRoot.id));
      fixture.files.remove(revisionName(second, secondHead.id));
      final view = await verify(
        receipts: settled()..remove(firstRoot.id),
        current: lineage(firstHead.id, [firstRoot, firstHead]),
      );
      expect(view.tailInitialized, isFalse);
      expect(view.atVerifiedTail, isFalse);
      await expectLater(verify(), throwsStateError);
    },
  );

  test(
    'adopted seal absence has distinct confirmed historical evidence',
    () async {
      fixture.files.remove(sealName(second));
      await expectLater(
        verify(observed: {firstRoot.id: second.id}),
        throwsA(
          isA<RevisionEpochMissingHistoricalSeal>()
              .having((e) => e.predecessor, 'predecessor', firstRoot.id)
              .having((e) => e.sealId, 'seal', second.id),
        ),
      );
    },
  );

  test(
    'genesis inventory recognizes two linked namespaces but no orphan or third',
    () async {
      fixture.files.clear();
      final genesis = RevisionGenesisProbeTransport(
        nonce: nonce,
        client: fixture.client,
        token: 'synthetic-revision-token',
        active: () => active,
      );
      final anchor = RevisionGenesisAnchor.prepare(
        tenant: transport.tenantId,
        user: transport.user,
        drive: fixture.driveId,
        root: fixture.rootId,
        snapshot: original.document.snapshot,
        createdAt: DateTime.utc(2026),
      );
      await genesis.createGenesisManifest(anchor.anchor);
      await genesis.create(anchor.revision);
      final one = await rotate(await genesis.load());
      final two = await rotate(await transport.loadSuccessor(one));
      final inventory = await genesis.inventory();
      expect(inventory.clean, isTrue);
      expect(inventory.graph.ids, {anchor.revision.id});
      expect(inventory.vacant, isFalse);
      final name = revisionName(one, one.successorRoot);
      final saved = fixture.files.remove(name)!;
      expect((await genesis.inventory()).unexpected, isTrue);
      fixture.files[name] = saved;
      final orphan = '${epochPrefix}seal-${'f' * 64}.json';
      fixture.files[orphan] = two.encode();
      expect((await genesis.inventory()).unexpected, isTrue);
      fixture.files.remove(orphan);
      expect((await genesis.inventory()).clean, isTrue);
      await rotate(await transport.loadSuccessor(two));
      expect((await genesis.inventory()).unexpected, isTrue);
    },
  );

  test('previously observed seal disappearance fails closed', () async {
    fixture.files.remove(sealName(second));
    await expectLater(
      verify(observed: {firstRoot.id: second.id}),
      throwsStateError,
    );
  });

  test(
    'late original-generation write freezes chain without deletion',
    () async {
      final late = revision('late-old-client', [original.id]);
      fixture.files[fixture.name(late.id)] = late.raw;
      final before = Map.of(fixture.files);
      await expectLater(
        verify(),
        throwsA(
          isA<RevisionEpochDrift>().having((e) => e.seal.id, 'seal', first.id),
        ),
      );
      expect(fixture.files, before);
    },
  );

  test(
    'moving inventory is not classified as confirmed historical drift',
    () async {
      final late = revision('late-old-client', [original.id]);
      fixture.files[fixture.name(late.id)] = late.raw;
      var scans = 0;
      await expectLater(
        verify(
          inventory: () async {
            final map = listing();
            if (++scans == 2) {
              final item = map[fixture.name(late.id)]!;
              map[fixture.name(late.id)] = (
                item: item.item,
                etag: 'moving',
                size: item.size,
              );
            }
            return map;
          },
        ),
        throwsA(allOf(isA<StateError>(), isNot(isA<RevisionEpochDrift>()))),
      );
    },
  );

  test('orphan epoch object and archive disappearance both refuse', () async {
    final name = '${epochPrefix}seal-${'f' * 64}.json';
    fixture.files[name] = first.encode();
    await expectLater(verify(), throwsStateError);
    fixture.files.remove(name);
    fixture.files.remove(
      '${fixture.archivePrefix}revision-${original.id}.json',
    );
    await expectLater(verify(), throwsStateError);
  });

  test('cycles and third transition exceed explicit chain bound', () async {
    final originalSeal = fixture.files[sealName(second)]!;
    final raw = jsonDecode(originalSeal) as Map<String, dynamic>;
    raw['successorRoot'] = original.id;
    fixture.files[sealName(second)] = jsonEncode(raw);
    await expectLater(verify(), throwsStateError);
    fixture.files[sealName(second)] = originalSeal;
    await rotate(await transport.loadSuccessor(second));
    await expectLater(verify(), throwsStateError);
  });

  test('actual Graph inventory rejects incomplete listing and foreign continuation', () async {
    final attempts = Map.of(fixture.attempts);
    fixture.omitLast = true;
    await expectLater(verify(), throwsA(anything));
    fixture.omitLast = false;
    fixture.foreignContinuation = true;
    await expectLater(verify(), throwsA(anything));
    fixture.foreignContinuation = false;
    fixture.omitListingVersions = true;
    await expectLater(verify(), throwsA(anything));
    fixture.omitListingVersions = false;
    expect((await verify()).atVerifiedTail, isTrue);
    expect(fixture.attempts, attempts);
  });

  test(
    'atomic journal accepts exact historical receipts and markers',
    () async {
      final artifacts = {
        for (final e in settled().entries) 'epoch_adopt_${e.key}': e.value,
        'epoch_observed_${original.id}':
            'skolary-epoch-fence-v1:observed:${first.id}',
        'epoch_seal_${firstRoot.id}':
            'skolary-epoch-attempt-v1:seal:${second.id}',
        'epoch_root_${firstRoot.id}':
            'skolary-epoch-attempt-v1:root:${second.id}',
      };
      final state = (
        base: lineage(secondHead.id, [secondRoot, secondHead]).encode(),
        pending: null as String?,
        frozen: false,
        artifacts: artifacts,
      );
      expect((await chain().verifyJournal(state)).atVerifiedTail, isTrue);
      expect(RevisionEpochChain.sameJournal(state, state), isTrue);
      expect(
        RevisionEpochChain.sameJournal(state, (
          base: state.base,
          pending: 'changed',
          frozen: false,
          artifacts: artifacts,
        )),
        isFalse,
      );
      for (final marker in {
        'epoch_observed_${'f' * 64}':
            'skolary-epoch-fence-v1:observed:${first.id}',
        'epoch_root_${original.id}':
            'skolary-epoch-attempt-v1:root:${second.id}',
        'epoch_blocked_${original.id}':
            'skolary-epoch-fence-v1:blocked:${first.id}',
        'epoch_unknown_${original.id}': first.id,
        'epoch_seal_${original.id}': 'malformed',
        'epoch_seal_${secondRoot.id}':
            'skolary-epoch-attempt-v1:seal:${second.id}',
      }.entries) {
        await expectLater(
          chain().verifyJournal((
            base: state.base,
            pending: state.pending,
            frozen: false,
            artifacts: {...artifacts, marker.key: marker.value},
          )),
          throwsStateError,
        );
      }
      await expectLater(
        chain().verifyJournal((
          base: state.base,
          pending: state.pending,
          frozen: true,
          artifacts: artifacts,
        )),
        throwsStateError,
      );
    },
  );

  test(
    'pending carry must bind the active lineage, never an old epoch',
    () async {
      final receipts = settled();
      receipts[firstRoot.id] = receipt(
        second,
        lineage(firstHead.id, [firstRoot, firstHead]),
        lineage(null, [secondRoot, secondHead]),
        format: 'skolary-epoch-carry-adoption-v1',
      );
      final seen = {secondRoot.id, secondHead.id};
      final artifacts = {
        for (final e in receipts.entries) 'epoch_adopt_${e.key}': e.value,
      };
      final candidate = revision('unconfirmed-carry', [secondHead.id]);
      Future<RevisionEpochChainView> check(String? pending) =>
          chain().verifyJournal((
            base: RevisionReplicaLineage(null, seen).encode(),
            pending: pending,
            frozen: false,
            artifacts: artifacts,
          ));
      String carry(SyncRevision rev, Set<String> observed) => utf8.decode(
        RevisionReplicaService.epochCarryIntent(
          revision: rev,
          localFingerprint: rev.document.snapshot.fingerprint,
          seen: observed,
        ),
      );
      final before = Map.of(fixture.attempts);
      // Missing candidate is uncertainty, not authority to retry.
      expect((await check(carry(candidate, seen))).atVerifiedTail, isTrue);
      // No new upload needed when the exact current head was adopted.
      expect((await check(carry(secondHead, seen))).atVerifiedTail, isTrue);
      await expectLater(check(null), throwsStateError);
      await expectLater(check('malformed'), throwsFormatException);
      await expectLater(
        check(carry(firstHead, {firstRoot.id, firstHead.id})),
        throwsStateError,
      );
      await expectLater(
        check(carry(candidate, {...seen, firstRoot.id})),
        throwsStateError,
      );
      final wrongKind =
          jsonDecode(carry(candidate, seen)) as Map<String, dynamic>;
      wrongKind['kind'] = 'local';
      await expectLater(check(jsonEncode(wrongKind)), throwsStateError);
      expect(fixture.attempts, before);
    },
  );

  test(
    'paired bridge receipts are inseparable and require final carry intent',
    () async {
      final middle = lineage(null, [firstRoot, firstHead]);
      final tail = lineage(null, [secondRoot, secondHead]);
      final bridge = receipt(
        first,
        lineage(original.id, [original]),
        middle,
        format: 'skolary-epoch-bridge-adoption-v1',
      );
      final carry = receipt(
        second,
        middle,
        tail,
        format: 'skolary-epoch-multicarry-adoption-v1',
      );
      final pair = {
        'epoch_adopt_${original.id}': bridge,
        'epoch_adopt_${firstRoot.id}': carry,
      };
      final pending = utf8.decode(
        RevisionReplicaService.epochCarryIntent(
          revision: revision('final-carry', [secondHead.id]),
          localFingerprint: secondHead.document.snapshot.fingerprint,
          seen: tail.seen,
        ),
      );
      Future<RevisionEpochChainView> check(
        Map<String, String> artifacts,
        RevisionReplicaLineage base,
        String? intent,
      ) => chain().verifyJournal((
        base: base.encode(),
        pending: intent,
        frozen: false,
        artifacts: artifacts,
      ));
      expect((await check(pair, tail, pending)).atVerifiedTail, isTrue);
      await expectLater(check(pair, tail, null), throwsStateError);
      await expectLater(
        check({'epoch_adopt_${original.id}': bridge}, middle, null),
        throwsStateError,
      );
      await expectLater(
        check({'epoch_adopt_${firstRoot.id}': carry}, tail, pending),
        throwsStateError,
      );
      await expectLater(
        check(
          {...pair, 'epoch_adopt_${original.id}': settled()[original.id]!},
          tail,
          pending,
        ),
        throwsStateError,
      );
      await expectLater(
        check(
          {
            ...pair,
            'epoch_adopt_${firstRoot.id}': receipt(
              second,
              lineage(null, [firstRoot]),
              tail,
              format: 'skolary-epoch-multicarry-adoption-v1',
            ),
          },
          tail,
          pending,
        ),
        throwsStateError,
      );
    },
  );

  test('changed complete listing and revoked session cannot verify', () async {
    var scans = 0;
    await expectLater(
      verify(
        inventory: () async {
          final map = listing();
          if (++scans == 2) {
            final item = map[fixture.name(original.id)]!;
            map[fixture.name(original.id)] = (
              item: item.item,
              etag: 'different',
              size: item.size,
            );
          }
          return map;
        },
      ),
      throwsStateError,
    );
    active = false;
    await expectLater(verify(), throwsStateError);
  });
}
