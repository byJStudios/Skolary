part of 'revision_probe_transport.dart';

/// Explicitly opt-in, unregistered account integration. The raw writable
/// Graph transport never escapes this library. The caller must own the
/// authenticated identity, repository and journal leases, and ensure the
/// legacy local writer is quiescent for the entire session. A false gate
/// cancels subsequent requests; already dispatched requests may still commit.
final class RevisionAccountSyncPreview {
  RevisionAccountSyncPreview._({
    required MicrosoftUser identity,
    required http.Client client,
    String? token,
    Future<String> Function()? tokenProvider,
    required this._sessionActive,
    required this.legacyQuiescent,
    required this.cutoverAuthorized,
    required this.repository,
    required this.storage,
    required this.pendingLegacyWrite,
    required this.allowInitialPublication,
  }) {
    final expected = JStudiosSchoolRepository.scopedFileName(
      identity.tenantId,
      identity.id,
    );
    if (repository.accountScope != expected ||
        !storage.isRevisionStore ||
        expected != 'school_${storage.scope}.sqlite') {
      throw ArgumentError('Foreign account preview storage.');
    }
    _cloud = _RevisionGraphTransport(
      'skolary-revision-v1-',
      !preflightOnly,
      'skolary-migration-v1.json',
      accountScoped: true,
      tenantId: identity.tenantId,
      user: identity.id,
      client: client,
      token: token,
      tokenProvider: tokenProvider,
      active: () => active,
    );
    if (SyntheticRevisionGenesis.accountPreviewEnabled &&
        repository.accountScope == RevisionStartupPolicy.approvedScope) {
      _genesis = SyntheticRevisionGenesis.accountPreview(
        cloud: RevisionGenesisProbeTransport._account(_cloud),
        repository: repository,
        storage: storage,
        authorized: () => active,
        legacyQuiescent: legacyQuiescent,
        pendingLegacyWrite: pendingLegacyWrite,
      );
    }
    _publisher = RevisionMigrationPublisher(
      cloud: _cloud,
      storage: storage,
      inspect: inspect,
      mayPublish: () => active && !preflightOnly,
    );
  }

  static const preflightOnly = bool.fromEnvironment(
    'SKOLARY_REVISION_PREFLIGHT_ONLY',
  );
  static const enabled =
      bool.fromEnvironment('SKOLARY_REVISION_STORAGE_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_WRITE_PREVIEW');

  factory RevisionAccountSyncPreview({
    required MicrosoftUser identity,
    required http.Client client,
    String? token,
    Future<String> Function()? tokenProvider,
    required bool Function() sessionActive,
    required bool Function() legacyQuiescent,
    required bool Function() cutoverAuthorized,
    required JStudiosSchoolRepository repository,
    required SqliteSyncStorage storage,
    required Future<bool> Function() pendingLegacyWrite,
    bool allowInitialPublication = true,
  }) {
    if (!enabled ||
        !sessionActive() ||
        !legacyQuiescent() ||
        !cutoverAuthorized()) {
      throw UnsupportedError('Account revision cutover is disabled.');
    }
    return RevisionAccountSyncPreview._(
      identity: identity,
      client: client,
      token: token,
      tokenProvider: tokenProvider,
      sessionActive: sessionActive,
      legacyQuiescent: legacyQuiescent,
      cutoverAuthorized: cutoverAuthorized,
      repository: repository,
      storage: storage,
      pendingLegacyWrite: pendingLegacyWrite,
      allowInitialPublication: allowInitialPublication,
    );
  }

  final bool Function() _sessionActive, legacyQuiescent, cutoverAuthorized;
  final Future<bool> Function() pendingLegacyWrite;
  final bool allowInitialPublication;
  final JStudiosSchoolRepository repository;
  final SqliteSyncStorage storage;
  late final _RevisionGraphTransport _cloud;
  late final RevisionMigrationPublisher _publisher;
  SyntheticRevisionGenesis? _genesis;
  bool _genesisAttached = false,
      _genesisBusy = false,
      _legacyMutationBusy = false;
  bool get genesisAvailable => _genesis != null && !preflightOnly;
  bool get genesisAttached => _genesisAttached;
  bool _closed = false,
      _attaching = false,
      _archiving = false,
      _replicaBusy = false,
      _replicaMutating = false;
  RevisionReplicaService? _replica;
  RevisionTransport? _epochPredecessor;
  RevisionEpochPublisher? _epochPublisher;
  RevisionEpochChain? _epochChain;
  String? _epochRoot, _writer;
  bool Function()? _mayImport;
  RevisionEpochSeal? _adoptedEpoch;
  RevisionEpochSeal? _publicationReview;
  bool get epochAvailable => _epochPublisher != null;
  bool get epochAdopted => _adoptedEpoch != null;
  bool get _epochEnabled =>
      RevisionEpochPublisher.accountPreviewEnabled &&
      repository.accountScope == RevisionStartupPolicy.approvedScope;
  final _operations = RevisionOperationLease();
  String get tenantId => _cloud.tenantId;
  String get user => _cloud.user;
  Stream<void> get changes => repository.changes;
  bool get active =>
      !_closed && _sessionActive() && legacyQuiescent() && cutoverAuthorized();

  Future<LegacyVersion?> _readLegacy() async {
    if (!active || await pendingLegacyWrite()) {
      throw const LegacyRevisionChanged();
    }
    final version = await _cloud._readNamedVersion(
      await _cloud._root(),
      'school-records-v080-v1.json',
    );
    await _cloud._scope();
    if (!active || await pendingLegacyWrite()) {
      throw const LegacyRevisionChanged();
    }
    return version;
  }

  Future<void> _publishFreezeWitness(RevisionMigrationAnchor anchor) async {
    if (!active || await _cloud.hasFreezeWitness()) return;
    if (!await storage.claimFreezeWitnessAttempt(storage.scope) || !active) {
      return;
    }
    try {
      await _cloud.createFreezeWitness(anchor);
    } catch (_) {
      // Do not retry an uncertain create. A local freeze still remains.
    }
  }

  /// Read-only preflight in the exact same pinned drive as publication.
  Future<RevisionMigrationReview> inspect() => _operations.run(
    _inspect,
    const RevisionMigrationReview(RevisionMigrationStatus.blocked),
  );
  Future<RevisionMigrationReview> _inspect() async {
    const blocked = RevisionMigrationReview(RevisionMigrationStatus.blocked);
    if (!active || _genesisBusy) return blocked;
    try {
      if (await pendingLegacyWrite()) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.pendingLegacyWrite,
        );
      }
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final version = await _readLegacy();
      final review = RevisionMigrationReview.compare(
        tenant: _cloud.tenantId,
        user: _cloud.user,
        local: local,
        itemId: version?.itemId,
        etag: version?.etag,
        legacyRaw: version?.raw,
        pendingLegacyWrite: await pendingLegacyWrite(),
      );
      if (review.status != RevisionMigrationStatus.readyForReview) {
        return review;
      }
      await repository.validateBackupTables(
        review.root!.document.snapshot.tables,
        expectedLocalFingerprint: local.fingerprint,
      );
      final fresh = await _readLegacy();
      if (fresh == null ||
          !review.anchor!.matches(
            itemId: fresh.itemId,
            etag: fresh.etag,
            raw: fresh.raw,
          )) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.legacyChanged,
        );
      }
      if (JStudiosV080Snapshot(tables: await repository.exportSyncTables())
              .fingerprint !=
          local.fingerprint) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.localDiverged,
        );
      }
      return active ? review : blocked;
    } catch (_) {
      return blocked;
    }
  }

  /// Requires an explicit review; never automatically invoked by a scheduler.
  Future<MigrationPublicationStatus> publish(
    RevisionMigrationReview approved,
  ) => _operations.run(
    () => _publish(approved),
    MigrationPublicationStatus.reviewRequired,
  );
  Future<MigrationPublicationStatus> _publish(
    RevisionMigrationReview approved,
  ) async {
    if (_genesisBusy ||
        _legacyMutationBusy ||
        !allowInitialPublication ||
        preflightOnly ||
        _replica != null ||
        _attaching ||
        _archiving) {
      return MigrationPublicationStatus.reviewRequired;
    }
    _legacyMutationBusy = true;
    try {
      return await _publisher.publish(approved);
    } finally {
      _legacyMutationBusy = false;
    }
  }

  Future<RevisionJoinReview> inspectExisting() => _operations.run(() async {
    if (_genesisBusy ||
        _legacyMutationBusy ||
        preflightOnly ||
        _replica != null ||
        _attaching ||
        _archiving) {
      return const RevisionJoinReview(RevisionJoinStatus.blocked);
    }
    return _publisher.inspectExisting(
      repository: repository,
      readLegacy: _readLegacy,
    );
  }, const RevisionJoinReview(RevisionJoinStatus.blocked));

  Future<MigrationPublicationStatus> adoptExisting(
    RevisionJoinReview approved,
  ) => _operations.run(() async {
    if (_genesisBusy ||
        _legacyMutationBusy ||
        preflightOnly ||
        _replica != null ||
        _attaching ||
        _archiving) {
      return MigrationPublicationStatus.reviewRequired;
    }
    _legacyMutationBusy = true;
    try {
      return await _publisher.adoptExisting(
        approved: approved,
        repository: repository,
        readLegacy: _readLegacy,
      );
    } finally {
      _legacyMutationBusy = false;
    }
  }, MigrationPublicationStatus.reviewRequired);

  // All genesis operations share the existing account operation lease.
  // Never expose the raw transport or allow initialization in join-only builds.
  bool get _genesisReady =>
      !_genesisBusy &&
      !_legacyMutationBusy &&
      genesisAvailable &&
      active &&
      _replica == null &&
      !_attaching &&
      !_archiving &&
      !_replicaBusy;
  Future<T> _runGenesis<T>(Future<T> Function() work) async {
    _genesisBusy = true;
    try {
      return await work();
    } finally {
      _genesisBusy = false;
    }
  }

  Future<GenesisReview?> inspectGenesis() => _operations.run(() async {
    if (!_genesisReady || !allowInitialPublication) return null;
    return _runGenesis(_genesis!.inspect);
  }, null);
  Future<GenesisJoinReview?> inspectGenesisJoin() => _operations.run(() async {
    if (!_genesisReady) return null;
    return _runGenesis(_genesis!.inspectJoin);
  }, null);
  Future<GenesisStatus> publishGenesis(
    GenesisReview review,
    Uint8List backup,
    String password,
  ) => _operations.run(() async {
    if (!_genesisReady || !allowInitialPublication) {
      return GenesisStatus.blocked;
    }
    return _runGenesis(
      () => _genesis!.publish(review, backup: backup, password: password),
    );
  }, GenesisStatus.blocked);
  Future<GenesisStatus> resumeGenesis(Uint8List backup, String password) =>
      _operations.run(() async {
        if (!_genesisReady || !allowInitialPublication) {
          return GenesisStatus.blocked;
        }
        return _runGenesis(
          () => _genesis!.resume(backup: backup, password: password),
        );
      }, GenesisStatus.blocked);
  Future<GenesisStatus> adoptGenesis(
    GenesisJoinReview review,
    Uint8List backup,
    String password,
  ) => _operations.run(() async {
    if (!_genesisReady) return GenesisStatus.blocked;
    return _runGenesis(
      () => _genesis!.adopt(review, backup: backup, password: password),
    );
  }, GenesisStatus.blocked);

  /// Reopen only an atomically completed local cutover, with a matching
  /// remote manifest, intact graph and unchanged legacy snapshot. No new root,
  /// no automatic adoption of an unknown account, no implicit fallback.
  Future<RevisionAccountReplica?> attach({
    required String writer,
    required bool Function() mayImport,
  }) => _operations.run<RevisionAccountReplica?>(
    () => _attach(writer: writer, mayImport: mayImport),
    null,
  );
  Future<RevisionAccountReplica?> _attach({
    required String writer,
    required bool Function() mayImport,
  }) async {
    if (_genesisBusy ||
        _legacyMutationBusy ||
        preflightOnly ||
        !active ||
        _attaching ||
        _archiving ||
        _replica != null) {
      return null;
    }
    _attaching = true;
    try {
      if (await storage.migrationFrozen(storage.scope)) return null;
      final journal = await storage.readMigrationJournal(storage.scope);
      final RevisionTransport guard;
      final String root;
      final bool genesis =
          journal != null &&
          jsonDecode(journal)['format'] == 'skolary-genesis-journal-v1';
      if (genesis) {
        final source = await _genesis?.epochPredecessor();
        if (source == null || !active) return null;
        guard = source.transport;
        root = source.anchor.rootId;
      } else {
        final anchor = await _publisher.completedEpochPredecessor();
        if (anchor == null || !active) return null;
        root = anchor.rootId;
        guard = MigrationGuardedRevisionTransport(
          inner: _cloud,
          anchor: anchor,
          readLegacy: _readLegacy,
          onDrift: () => storage.recordMigrationFreeze(storage.scope),
          onConfirmedDrift: () async {
            if (_replicaMutating) await _publishFreezeWitness(anchor);
          },
        );
      }
      final scope = storage.scope;
      final lineage = RevisionReplicaLineage.decode(
        await storage.readBase(scope),
      );
      final adopted = await storage.readEpochAdoption(scope, root);
      final seal = await _observeEpochSeal(root, deferMissing: _epochEnabled);
      RevisionEpochChain? accountChain;
      RevisionEpochChainView? accountView;
      if (_epochEnabled) {
        final state = await storage.readEpochState(scope);
        if (state.base != lineage.encode() ||
            state.artifacts['epoch_adopt_$root'] != adopted) {
          return null;
        }
        final chain = RevisionEpochChain(
          origin: guard,
          originRoot: root,
          cloud: _cloud,
          archive: _cloud,
          readInventory: _cloud._readCompleteInventory,
          originPrefix: _cloud._prefix,
          epochPrefix: _cloud._epochPrefix,
          archivePrefix: 'skolary-archive-v1-',
          matchArchiveRevision: _cloud.matchesArchivedRevision,
        );
        final view = await _verifyEpochJournal(chain, state);
        accountChain = chain;
        accountView = view;
        if ((view.seals.isEmpty
                ? seal != null
                : view.seals.first.id != seal?.id) ||
            !active) {
          return null;
        }
      }
      final RevisionEpochPublisher? epoch = _epochEnabled
          ? RevisionEpochPublisher.accountPreview(
              predecessor: guard,
              archive: _cloud,
              cloud: _cloud,
              storage: storage,
              inspect: _inspectCheckpoint,
              authorized: () => active,
            )
          : null;
      final RevisionTransport replicaGuard;
      if (accountChain != null && accountView != null) {
        // Install only the locally adopted generation. The guard checks the
        // full chain again on every operation; a sealed generation stays
        // attached for explicit review, never ordinary synchronization.
        replicaGuard = _AccountEpochGenerationGuard(
          this,
          accountChain,
          accountView.activeRoot,
        );
      } else if (adopted != null) {
        if (epoch == null || seal == null) return null;
        final reopened = await epoch.reopenAdopted(seal);
        if (reopened == null || !active) return null;
        replicaGuard = reopened;
      } else {
        if (!lineage.seen.contains(root)) return null;
        await guard.load(previouslySeen: lineage.seen);
        if (!active) return null;
        // An existing seal is not a permission to adopt. Attach paused;
        // every old-generation replica operation is fenced.
        replicaGuard = EpochPredecessorFence(
          guard,
          _cloud,
          root,
          storage: storage,
        );
      }
      if (!active) return null;
      _genesisAttached = genesis;
      _epochPredecessor = guard;
      _epochRoot = root;
      _epochPublisher = epoch;
      _epochChain = accountChain;
      _adoptedEpoch = adopted == null ? null : seal;
      if (accountChain != null && accountView != null) {
        _configureEpochGeneration(accountChain, accountView);
      }
      _writer = writer;
      _mayImport = mayImport;
      _installReplica(replicaGuard);
      return RevisionAccountReplica._(this);
    } catch (_) {
      return null;
    } finally {
      _attaching = false;
    }
  }

  /// Account owner persists stable drift and confirmed seal observations.
  /// The chain verifier has no storage side effects. An incomplete listing
  /// or transport error merely refuses this operation, not a permanent freeze.
  Future<RevisionEpochChainView> _verifyEpochJournal(
    RevisionEpochChain chain,
    EpochJournalSnapshot state, {
    String? historicalRoot,
    RevisionEpochSeal? publicationReview,
    bool reviewIntermediate = false,
  }) async {
    final scope = storage.scope;
    final RevisionEpochChainView view;
    final observed = <String, RevisionEpochSeal>{};
    try {
      view = await chain.verifyJournal(
        state,
        historicalRoot: historicalRoot,
        publicationReview: publicationReview,
        reviewIntermediate: reviewIntermediate,
        onSealRead: (seal) {
          observed.putIfAbsent(seal.predecessor, () => seal);
        },
      );
    } catch (error) {
      if (active) {
        if (error is RevisionEpochDrift) {
          await storage.recordEpochFence(
            scope,
            error.seal.predecessor,
            'blocked',
            error.seal.id,
          );
        } else if (error is RevisionEpochMissingHistoricalSeal) {
          await storage.recordEpochFence(
            scope,
            error.predecessor,
            'blocked',
            error.sealId,
          );
        }
        // Keep exact scope-checked seal evidence even when a later archive
        // read or final inventory recheck fails. Never replace older evidence.
        for (final seal in observed.values) {
          if (!active) break;
          final prior = state.artifacts['epoch_observed_${seal.predecessor}'];
          if (prior == null ||
              prior == 'skolary-epoch-fence-v1:observed:${seal.id}') {
            await storage.recordEpochFence(
              scope,
              seal.predecessor,
              'observed',
              seal.id,
            );
          }
        }
      }
      rethrow;
    }
    if (!active ||
        !RevisionEpochChain.sameJournal(
          state,
          await storage.readEpochState(scope),
        )) {
      throw StateError('Epoch journal changed during verification.');
    }
    final expected = Map<String, String>.of(state.artifacts);
    for (final seal in view.seals) {
      if (!active) throw StateError('Epoch session ended.');
      final key = 'epoch_observed_${seal.predecessor}';
      final raw = 'skolary-epoch-fence-v1:observed:${seal.id}';
      if (expected[key] != raw) {
        await storage.recordEpochFence(
          scope,
          seal.predecessor,
          'observed',
          seal.id,
        );
        expected[key] = raw;
      }
    }
    if (!active ||
        !RevisionEpochChain.sameJournal((
          base: state.base,
          pending: state.pending,
          frozen: state.frozen,
          artifacts: expected,
        ), await storage.readEpochState(scope))) {
      throw StateError('Epoch journal changed during observation.');
    }
    return view;
  }

  void _configureEpochGeneration(
    RevisionEpochChain chain,
    RevisionEpochChainView view,
  ) {
    _epochRoot = view.activeRoot;
    _adoptedEpoch = view.adoptedCount == 0
        ? null
        : view.seals[view.adoptedCount - 1];
    final predecessor = view.adoptedCount == 0
        ? chain.origin
        : _AccountEpochHistoryReader(this, chain, view.activeRoot);
    _epochPredecessor = predecessor;
    _epochPublisher = view.adoptedCount >= RevisionEpochChain.maxTransitions
        ? null
        : RevisionEpochPublisher.accountPreview(
            predecessor: predecessor,
            archive: _cloud,
            cloud: _cloud,
            storage: storage,
            inspect: _inspectCheckpoint,
            authorized: () => active,
          );
  }

  Future<void> _installAdoptedEpoch(
    RevisionEpochSeal approved,
    RevisionTransport previousGuard,
  ) async {
    final chain = _epochChain;
    if (chain == null) {
      _adoptedEpoch = approved;
      _epochPublisher = null;
      _installReplica(previousGuard);
      return;
    }
    // A receipt was already committed; never roll it back if verification
    // fails. Reopening the account reconstructs it from durable evidence.
    _epochPublisher = null;
    final view = await _verifyEpochJournal(
      chain,
      await storage.readEpochState(storage.scope),
    );
    if (!active ||
        view.activeRoot != approved.successorRoot ||
        view.adoptedCount == 0 ||
        view.seals[view.adoptedCount - 1].id != approved.id ||
        !view.atVerifiedTail) {
      throw StateError('Adopted epoch unavailable.');
    }
    _configureEpochGeneration(chain, view);
    _installReplica(_AccountEpochGenerationGuard(this, chain, view.activeRoot));
  }

  void _installReplica(RevisionTransport guard) {
    _replica = RevisionReplicaService(
      transport: guard,
      repository: repository,
      storage: storage,
      writer: _writer!,
      mayImport: () => active && (_mayImport?.call() ?? false),
      reviewedCreate: guard is _AccountEpochGenerationGuard
          ? guard.recoverCreate
          : null,
    );
  }

  /// Any confirmed seal observation is sticky across restart, including
  /// observation in an otherwise read-only review. Never resume a prior
  /// generation merely because the remote seal disappears.
  Future<RevisionEpochSeal?> _observeEpochSeal(
    String root, {
    bool deferMissing = false,
  }) async {
    final seal = await _cloud.readEpochSeal(root);
    final observed = await storage.readEpochFence(
      storage.scope,
      root,
      'observed',
    );
    if (seal == null) {
      if (observed != null && !deferMissing) {
        throw StateError('Previously observed seal missing.');
      }
      return null;
    }
    await storage.recordEpochFence(storage.scope, root, 'observed', seal.id);
    return seal;
  }

  /// Explicitly reviewed first generation transition. Returning an existing
  /// seal permits reconciliation, never an unconditional new upload.
  Future<RevisionEpochSeal?> inspectEpoch() => _operations.run(() async {
    if (!active ||
        !epochAvailable ||
        _archiving ||
        _replicaBusy ||
        _attaching) {
      return null;
    }
    _archiving = true;
    try {
      return await _inspectEpoch();
    } catch (_) {
      return null;
    } finally {
      _archiving = false;
    }
  }, null);
  Future<RevisionEpochSeal?> _inspectEpoch() async {
    if (!active || !epochAvailable) return null;
    final epoch = _epochPublisher!, root = _epochRoot!;
    final existing = await _observeEpochSeal(root);
    if (existing != null) {
      // Preserve diagnostics even for interrupted root publication, but
      // refuse a transition when old records changed after sealing.
      if ((await epoch.inspectPredecessor(existing)).status !=
          EpochPredecessorStatus.exact) {
        return null;
      }
      await epoch.verifiedRoot(existing);
      return active ? existing : null;
    }
    final cp = (await _inspectCheckpoint()).checkpoint;
    return cp == null ? null : epoch.prepare(cp);
  }

  /// A sealed intermediate is never opened with an ordinary successor
  /// fence. Inspect its exact graph as part of the full verified chain.
  Future<
    ({
      EpochCarryReview review,
      EpochJournalSnapshot state,
      SyncRevisionGraph next,
      SyncRevisionGraph? tail,
      RevisionEpochSeal? tailSeal,
      String localFingerprint,
    })?
  >
  _inspectIntermediate(RevisionEpochSeal seal) async {
    final chain = _epochChain;
    if (chain == null || !active) return null;
    final scope = storage.scope;
    final state = await storage.readEpochState(scope);
    final view = await _verifyEpochJournal(
      chain,
      state,
      reviewIntermediate: true,
    );
    final next = view.nextSealedGraph;
    if (next == null) return null;
    if (!view.tailInitialized ||
        view.activeRoot != seal.predecessor ||
        view.seals[view.adoptedCount].encode() != seal.encode()) {
      throw StateError('Intermediate transition not verified.');
    }
    final lineage = RevisionReplicaLineage.decode(state.base);
    final local = JStudiosV080Snapshot(
      tables: await repository.exportSyncTables(),
    );
    var review = EpochCarryReview.inspect(
      seal: seal,
      predecessor: view.activeGraph,
      successor: next,
      oldBase: lineage.base ?? '',
      seen: lineage.seen,
      local: local,
      hasPending: state.pending != null,
    );
    // Review both three-way merges without applying intermediate data.
    // Conservatively reject conflicts at either transition, even if a
    // later edit might coincidentally mask the conflict.
    SyncRevisionGraph? tail;
    RevisionEpochSeal? tailSeal;
    if (review.status == EpochCarryStatus.mergeCandidate) {
      tail = view.reviewedTailGraph;
      tailSeal = view.seals.last;
      if (tail == null ||
          tailSeal.predecessor != seal.successorRoot ||
          view.seals.length != view.adoptedCount + 2 ||
          next.heads.length != 1) {
        throw StateError('Final carry tail unavailable.');
      }
      final first = review;
      final second = EpochCarryReview.inspect(
        seal: tailSeal,
        predecessor: next,
        successor: tail,
        oldBase: next.heads.single,
        seen: next.ids,
        local: first.candidate!,
        hasPending: false,
      );
      review =
          second.status == EpochCarryStatus.unchanged ||
              second.status == EpochCarryStatus.mergeCandidate
          ? EpochCarryReview(
              EpochCarryStatus.mergeCandidate,
              candidate: second.candidate,
              ticket: SyncRevision.digest(
                jsonEncode({
                  'format': 'skolary-multihop-carry-review-v1',
                  'first': first.ticket,
                  'second': second.ticket,
                  'firstSeal': seal.id,
                  'secondSeal': tailSeal.id,
                }),
              ),
            )
          : EpochCarryReview(second.status);
    }
    final accepted =
        review.status == EpochCarryStatus.receiveReady ||
        review.status == EpochCarryStatus.unchanged ||
        review.status == EpochCarryStatus.mergeCandidate;
    if (accepted && review.candidate != null) {
      await repository.validateBackupTables(
        review.candidate!.tables,
        expectedLocalFingerprint: local.fingerprint,
      );
    }
    final latest = await storage.readEpochState(scope);
    if (!active ||
        latest.frozen ||
        latest.base != state.base ||
        latest.pending != state.pending ||
        JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                .fingerprint !=
            local.fingerprint) {
      throw StateError('Intermediate review changed.');
    }
    return (
      review: review,
      state: latest,
      next: next,
      tail: tail,
      tailSeal: tailSeal,
      localFingerprint: local.fingerprint,
    );
  }

  Future<bool> _adoptIntermediate(
    RevisionEpochSeal seal,
    String expectedLocalFingerprint,
  ) async {
    final first = await _inspectIntermediate(seal);
    if (first == null) return false;
    final second = await _inspectIntermediate(seal);
    if (second == null ||
        !active ||
        first.review.ticket != second.review.ticket ||
        first.review.status != second.review.status ||
        !RevisionEpochChain.sameJournal(first.state, second.state) ||
        first.localFingerprint != expectedLocalFingerprint ||
        second.localFingerprint != expectedLocalFingerprint ||
        (second.review.status != EpochCarryStatus.receiveReady &&
            second.review.status != EpochCarryStatus.unchanged)) {
      return false;
    }
    final receiveOnly = second.review.status == EpochCarryStatus.receiveReady;
    await storage.adoptEpochLineage(
      storage.scope,
      predecessor: seal.predecessor,
      sealId: seal.id,
      expectedBase: second.state.base!,
      receiveOnly: receiveOnly,
      nextBase: utf8.encode(
        RevisionReplicaLineage(
          receiveOnly ? null : second.next.heads.single,
          second.next.ids,
        ).encode(),
      ),
    );
    _epochPublisher = null;
    final chain = _epochChain!;
    final view = await _verifyEpochJournal(
      chain,
      await storage.readEpochState(storage.scope),
    );
    if (!active ||
        view.activeRoot != seal.successorRoot ||
        view.atVerifiedTail ||
        !view.tailInitialized) {
      return false;
    }
    _configureEpochGeneration(chain, view);
    _installReplica(_AccountEpochGenerationGuard(this, chain, view.activeRoot));
    return true;
  }

  Future<EpochPublicationStatus> _adoptMultiCarry(
    RevisionEpochSeal seal,
    String ticket,
    String expectedLocalFingerprint,
  ) async {
    final first = await _inspectIntermediate(seal);
    if (first == null ||
        first.review.status != EpochCarryStatus.mergeCandidate ||
        first.review.ticket != ticket ||
        first.localFingerprint != expectedLocalFingerprint) {
      return EpochPublicationStatus.reviewRequired;
    }
    final second = await _inspectIntermediate(seal);
    if (second == null ||
        second.review.status != EpochCarryStatus.mergeCandidate ||
        second.review.ticket != ticket ||
        second.localFingerprint != expectedLocalFingerprint ||
        !RevisionEpochChain.sameJournal(first.state, second.state) ||
        !active) {
      return EpochPublicationStatus.reviewRequired;
    }
    final tail = second.tail!, tailSeal = second.tailSeal!;
    final candidate = second.review.candidate!, head = tail[tail.heads.single]!;
    final revision = candidate.fingerprint == head.document.snapshot.fingerprint
        ? head
        : SyncRevision.create(
            JStudiosV080CloudDocument(
              tenantId: seal.tenant,
              userId: seal.user,
              snapshot: candidate,
              writer: 'skolary-epoch-carry-v1:$ticket',
              writtenAt: head.document.writtenAt,
            ),
            [head.id],
          );
    if (revision.id != head.id && !tail.canAppend(revision)) {
      return EpochPublicationStatus.reviewRequired;
    }
    if (!active ||
        JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                .fingerprint !=
            expectedLocalFingerprint) {
      return EpochPublicationStatus.reviewRequired;
    }
    await storage.adoptEpochBridge(
      storage.scope,
      firstRoot: seal.predecessor,
      firstSeal: seal.id,
      secondRoot: tailSeal.predecessor,
      secondSeal: tailSeal.id,
      expectedBase: second.state.base!,
      expectedArtifacts: second.state.artifacts,
      intermediateBase: utf8.encode(
        RevisionReplicaLineage(null, second.next.ids).encode(),
      ),
      finalBase: utf8.encode(RevisionReplicaLineage(null, tail.ids).encode()),
      carryIntent: RevisionReplicaService.epochCarryIntent(
        revision: revision,
        localFingerprint: expectedLocalFingerprint,
        seen: tail.ids,
      ),
    );
    _epochPublisher = null;
    final chain = _epochChain!;
    final view = await _verifyEpochJournal(
      chain,
      await storage.readEpochState(storage.scope),
    );
    if (!active ||
        !view.atVerifiedTail ||
        view.activeRoot != tailSeal.successorRoot) {
      return EpochPublicationStatus.blocked;
    }
    _configureEpochGeneration(chain, view);
    final guard = _AccountEpochGenerationGuard(this, chain, view.activeRoot);
    _installReplica(guard);
    // Exactly one dispatch, only to the verified final generation. A lost
    // response or changed tail leaves the durable intent pending.
    if (revision.id != head.id) {
      try {
        final fresh = await guard.load(previouslySeen: tail.ids);
        if (fresh.ids.length == tail.ids.length &&
            fresh.heads.length == 1 &&
            fresh.heads.single == head.id &&
            active &&
            JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                    .fingerprint ==
                expectedLocalFingerprint) {
          await guard.create(revision);
        }
      } catch (_) {
        /* No automatic replay. */
      }
    }
    return EpochPublicationStatus.carryPending;
  }

  Future<EpochCarryReview?> inspectEpochCarry(RevisionEpochSeal seal) =>
      _operations.run(() async {
        if (!active ||
            !epochAvailable ||
            _archiving ||
            _replicaBusy ||
            _attaching ||
            seal.predecessor != _epochRoot) {
          return null;
        }
        _archiving = true;
        try {
          if ((await _cloud.readEpochSeal(seal.predecessor))?.encode() !=
              seal.encode()) {
            return null;
          }
          final intermediate = await _inspectIntermediate(seal);
          if (intermediate != null) return intermediate.review;
          return await _epochPublisher!.inspectCarry(seal, repository);
        } catch (_) {
          return null;
        } finally {
          _archiving = false;
        }
      }, null);

  /// No import at rotation. The exact local encrypted backup and settled
  /// successor are required. Older divergent devices stay blocked for review.
  Future<EpochPublicationStatus> confirmEpoch(
    RevisionEpochSeal approved,
    Uint8List backup,
    String password, {
    String? carryTicket,
  }) => _operations.run(() async {
    if (!active ||
        !epochAvailable ||
        _archiving ||
        _replicaBusy ||
        _attaching) {
      return EpochPublicationStatus.busy;
    }
    _archiving = true;
    try {
      final plan = await SchoolBackupService(repository)
          .prepare(backup, password);
      if (!plan.unchanged || !active) {
        return EpochPublicationStatus.reviewRequired;
      }
      final fresh = await _inspectEpoch();
      if (fresh?.encode() != approved.encode() || !active) {
        return EpochPublicationStatus.stale;
      }
      final epoch = _epochPublisher!;
      _publicationReview = approved;
      final existing = await _cloud.readEpochSeal(approved.predecessor);
      // Readback can establish a completed root on a second device.
      final successor = existing == null
          ? null
          : await _cloud.loadSuccessor(approved);
      if (successor == null || successor.ids.isEmpty) {
        if (carryTicket != null) return EpochPublicationStatus.reviewRequired;
        final result = await epoch.publish(approved);
        if (result != EpochPublicationStatus.complete) return result;
      }
      final intermediate = existing == null
          ? null
          : await _inspectIntermediate(approved);
      if (intermediate != null) {
        if (carryTicket != null) {
          return await _adoptMultiCarry(
            approved,
            carryTicket,
            plan.currentFingerprint,
          );
        }
        return await _adoptIntermediate(approved, plan.currentFingerprint)
            ? EpochPublicationStatus.complete
            : EpochPublicationStatus.reviewRequired;
      }
      if (carryTicket != null) {
        if (!await epoch.adoptCarry(
          approved,
          repository,
          ticket: carryTicket,
          expectedLocalFingerprint: plan.currentFingerprint,
        )) {
          return EpochPublicationStatus.reviewRequired;
        }
        final guard = await epoch.reopenAdopted(approved);
        if (guard == null || !active) return EpochPublicationStatus.blocked;
        await _installAdoptedEpoch(approved, guard);
        return EpochPublicationStatus.carryPending;
      }
      final adopted = await epoch.adoptSettled(
        approved,
        repository,
        expectedLocalFingerprint: plan.currentFingerprint,
      );
      if (adopted != EpochCarryStatus.unchanged &&
          adopted != EpochCarryStatus.receiveReady) {
        return EpochPublicationStatus.reviewRequired;
      }
      final guard = await epoch.reopenAdopted(approved);
      if (guard == null || !active) return EpochPublicationStatus.blocked;
      await _installAdoptedEpoch(approved, guard);
      return EpochPublicationStatus.complete;
    } catch (_) {
      return EpochPublicationStatus.blocked;
    } finally {
      _publicationReview = null;
      _archiving = false;
    }
  }, EpochPublicationStatus.blocked);

  /// Read-only diagnosis of a frozen migration. No write permission is
  /// issued, even when the previous version later appears again.
  Future<RevisionLegacyDriftReview> inspectLegacyDrift() => _operations.run(
    _inspectLegacyDrift,
    const RevisionLegacyDriftReview(RevisionLegacyDriftStatus.blocked),
  );
  Future<RevisionLegacyDriftReview> _inspectLegacyDrift() async {
    const blocked = RevisionLegacyDriftReview(
      RevisionLegacyDriftStatus.blocked,
    );
    if (!active) return blocked;
    try {
      final anchor = await _publisher.completedAnchor();
      if (anchor == null) return blocked;
      final scope = storage.scope;
      final raw = await storage.readBase(scope);
      if (await storage.readPendingWrite(scope) != null) return blocked;
      final lineage = RevisionReplicaLineage.decode(raw);
      if ((await _cloud.readManifest())?.encode() != anchor.encode()) {
        return const RevisionLegacyDriftReview(
          RevisionLegacyDriftStatus.manifestChanged,
        );
      }
      final legacy = await _readLegacy();
      final graph = await _cloud.load(previouslySeen: lineage.seen);
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final result = RevisionLegacyDriftReview.compare(
        anchor: anchor,
        graph: graph,
        lineage: lineage,
        local: local,
        legacy: legacy,
      );
      final candidate = result.candidate;
      if (candidate != null) {
        await repository.validateBackupTables(
          candidate.tables,
          expectedLocalFingerprint: local.fingerprint,
        );
      }
      if (!active ||
          await _readLegacy() != legacy ||
          (await _cloud.readManifest())?.encode() != anchor.encode() ||
          (await _cloud.load(previouslySeen: graph.ids)).ids.length !=
              graph.ids.length ||
          await storage.readBase(scope) != raw ||
          await storage.readPendingWrite(scope) != null ||
          JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                  .fingerprint !=
              local.fingerprint) {
        return blocked;
      }
      return active ? result : blocked;
    } catch (_) {
      return blocked;
    }
  }

  /// Verified checkpoint index, only at a completely synchronized head.
  /// Does not upload an archive, prune history or release the capacity guard.
  Future<RevisionCheckpointReview> inspectCheckpoint() => _operations.run(
    _inspectCheckpoint,
    const RevisionCheckpointReview(RevisionCheckpointStatus.blocked),
  );
  Future<RevisionCheckpointReview> _inspectCheckpoint() async {
    const blocked = RevisionCheckpointReview(RevisionCheckpointStatus.blocked);
    if (!active || (epochAdopted && !epochAvailable)) return blocked;
    try {
      final scope = storage.scope;
      if (epochAdopted) {
        final chain = _epochChain!, root = _epochRoot!;
        final state = await storage.readEpochState(scope);
        final review = _publicationReview;
        final view = await _verifyEpochJournal(
          chain,
          state,
          historicalRoot: root,
          publicationReview: review,
        );
        final publication =
            review != null &&
            review.predecessor == root &&
            (view.unconfirmedPublication ||
                (view.seals.length == view.adoptedCount + 1 &&
                    view.seals.last.id == review.id));
        if (view.activeRoot != root || (!view.atVerifiedTail && !publication)) {
          return blocked;
        }
        final graph = view.activeGraph;
        final local = JStudiosV080Snapshot(
          tables: await repository.exportSyncTables(),
        );
        final result = RevisionCheckpointReview.inspectVerifiedRoot(
          verifiedRoot: graph[root]!,
          graph: graph,
          lineage: RevisionReplicaLineage.decode(state.base),
          local: local,
          hasPending: state.pending != null,
        );
        final fresh = await storage.readEpochState(scope);
        if (!active ||
            fresh.frozen ||
            fresh.base != state.base ||
            fresh.pending != state.pending ||
            JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                    .fingerprint !=
                local.fingerprint) {
          return blocked;
        }
        return result;
      }
      if (await storage.migrationFrozen(scope)) return blocked;
      final genesisAnchor = _genesisAttached
          ? await _genesis!.completedAnchor()
          : null;
      final anchor = _genesisAttached
          ? null
          : await _publisher.completedAnchor();
      if (anchor == null && genesisAnchor == null) return blocked;
      final raw = await storage.readBase(scope);
      final pending = await storage.readPendingWrite(scope);
      final lineage = RevisionReplicaLineage.decode(raw);
      final guard =
          _epochPredecessor ??
          (genesisAnchor != null
              ? await _genesis!.attach()
              : MigrationGuardedRevisionTransport(
                  inner: _cloud,
                  anchor: anchor!,
                  readLegacy: _readLegacy,
                  onDrift: () => storage.recordMigrationFreeze(scope),
                ));
      if (guard == null) return blocked;
      final graph = await guard.load(previouslySeen: lineage.seen);
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final result = genesisAnchor != null
          ? RevisionCheckpointReview.inspectGenesis(
              anchor: genesisAnchor,
              graph: graph,
              lineage: lineage,
              local: local,
              hasPending: pending != null,
            )
          : RevisionCheckpointReview.inspect(
              anchor: anchor!,
              graph: graph,
              lineage: lineage,
              local: local,
              hasPending: pending != null,
            );
      if (!active ||
          await storage.migrationFrozen(scope) ||
          await storage.readBase(scope) != raw ||
          await storage.readPendingWrite(scope) != pending ||
          JStudiosV080Snapshot(tables: await repository.exportSyncTables())
                  .fingerprint !=
              local.fingerprint) {
        return blocked;
      }
      return result;
    } catch (_) {
      return blocked;
    }
  }

  /// Explicit archive publication. No deletion, epoch switch or unfreeze.
  Future<RevisionArchiveStatus> publishArchive(
    RevisionHistoryCheckpoint approved,
  ) => _operations.run(
    () => _publishArchive(approved),
    RevisionArchiveStatus.blocked,
  );
  Future<RevisionArchiveStatus> _publishArchive(
    RevisionHistoryCheckpoint approved,
  ) async {
    if (preflightOnly ||
        !active ||
        (epochAdopted && !epochAvailable) ||
        _archiving ||
        _attaching ||
        _replicaBusy) {
      return RevisionArchiveStatus.busy;
    }
    _archiving = true;
    try {
      if (await storage.migrationFrozen(storage.scope)) {
        return RevisionArchiveStatus.blocked;
      }
      if (_epochRoot != null && await _observeEpochSeal(_epochRoot!) != null) {
        return RevisionArchiveStatus.blocked;
      }
      final RevisionTransport? guard;
      if (epochAdopted) {
        guard = _epochPredecessor;
      } else if (_genesisAttached) {
        guard = await _genesis!.attach();
      } else {
        final anchor = await _publisher.completedAnchor();
        if (anchor == null) return RevisionArchiveStatus.blocked;
        guard = MigrationGuardedRevisionTransport(
          inner: _cloud,
          anchor: anchor,
          readLegacy: _readLegacy,
          onDrift: () => storage.recordMigrationFreeze(storage.scope),
          onConfirmedDrift: () async {
            if (_replicaMutating) await _publishFreezeWitness(anchor);
          },
        );
      }
      if (guard == null) return RevisionArchiveStatus.blocked;
      return await RevisionArchivePublisher(
        cloud: _cloud,
        guarded: guard,
        storage: storage,
        inspect: inspectCheckpoint,
        active: () => active,
      ).publish(approved);
    } catch (_) {
      return RevisionArchiveStatus.blocked;
    } finally {
      _archiving = false;
    }
  }

  Future<bool> isFrozen() =>
      _operations.run(() => storage.migrationFrozen(storage.scope), true);

  /// Revokes all exposed runners without closing caller-owned resources.
  void revoke() {
    _closed = true;
    _operations.revoke();
    _cloud.revokeCredentials();
    _cloud.clearCache();
  }

  /// Revoke first, then drain before the owner closes SQLite or signs out.
  Future<void> revokeAndDrain() async {
    revoke();
    await _operations.drain();
    await _cloud.drainCredentials();
  }
}

/// Historical access for the reviewed publisher only. It can read a sealed
/// adopted predecessor but cannot dispatch any revision.
final class _AccountEpochHistoryReader implements RevisionTransport {
  _AccountEpochHistoryReader(this.owner, this.chain, this.root);
  final RevisionAccountSyncPreview owner;
  final RevisionEpochChain chain;
  final String root;
  @override
  String get tenantId => chain.origin.tenantId;
  @override
  String get user => chain.origin.user;
  @override
  bool Function() get active =>
      () => owner.active && owner._epochEnabled && chain.origin.active();
  @override
  bool get allowsSyntheticBootstrap => false;

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    if (!active()) throw StateError('Historical reader unavailable.');
    final view = await owner._verifyEpochJournal(
      chain,
      await owner.storage.readEpochState(owner.storage.scope),
      historicalRoot: root,
      publicationReview: owner._publicationReview,
    );
    final graph = view.requestedHistory;
    if (!active() || graph == null || !graph.ids.containsAll(previouslySeen)) {
      throw StateError('Historical graph unavailable.');
    }
    return graph;
  }

  @override
  Future<void> create(SyncRevision revision) async =>
      throw StateError('Historical reader has no write authority.');
}

/// The active generation transport never recursively wraps older successor
/// fences. It verifies the complete journal and chain once per read, and
/// before/after each create. A chain view alone cannot authorize a write:
/// scope, session, exact pending intent, parent set and capacity are required.
final class _AccountEpochGenerationGuard implements RevisionTransport {
  _AccountEpochGenerationGuard(this.owner, this.chain, this.root);
  final RevisionAccountSyncPreview owner;
  final RevisionEpochChain chain;
  final String root;
  bool _sealed = false;
  @override
  String get tenantId => chain.origin.tenantId;
  @override
  String get user => chain.origin.user;
  @override
  bool Function() get active =>
      () =>
          !_sealed &&
          owner.active &&
          owner._epochEnabled &&
          chain.origin.active();
  @override
  bool get allowsSyntheticBootstrap => false;

  Future<({RevisionEpochChainView view, EpochJournalSnapshot state})> _verified(
    Set<String> previouslySeen,
  ) async {
    if (!active()) throw StateError('Epoch generation unavailable.');
    // Observe the active slot even if an incomplete archive would prevent
    // full chain verification. Do not lose that evidence on a later 404.
    if (await owner._observeEpochSeal(root) != null) {
      _sealed = true;
      throw StateError('Epoch generation sealed.');
    }
    final state = await owner.storage.readEpochState(owner.storage.scope);
    final RevisionEpochChainView view;
    try {
      view = await owner._verifyEpochJournal(chain, state);
    } on RevisionEpochDrift {
      _sealed = true;
      rethrow;
    } on RevisionEpochMissingHistoricalSeal {
      _sealed = true;
      rethrow;
    }
    if (!view.atVerifiedTail || view.activeRoot != root) {
      _sealed = true;
      throw StateError('Epoch generation is sealed or superseded.');
    }
    if (!active() || !view.activeGraph.ids.containsAll(previouslySeen)) {
      throw StateError('Epoch generation history unavailable.');
    }
    return (view: view, state: state);
  }

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async => (await _verified(previouslySeen)).view.activeGraph;

  Future<void> recoverCreate(
    SyncRevision revision,
    String? base,
    String pending,
    Set<String> seen,
    String local,
    String ticket,
  ) async {
    Future<void> verify() async {
      final checked = await _verified(seen);
      final graph = checked.view.activeGraph;
      if (checked.state.base != base ||
          checked.state.pending != pending ||
          graph.ids.length != seen.length ||
          graph[revision.id] != null ||
          graph.heads.length != revision.parents.length ||
          !graph.heads.toSet().containsAll(revision.parents) ||
          !graph.canAppend(revision) ||
          jsonDecode(pending)['revision'] != revision.raw ||
          jsonDecode(pending)['local'] != local ||
          JStudiosV080Snapshot(
                tables: await owner.repository.exportSyncTables(),
              ).fingerprint !=
              local ||
          !RevisionEpochChain.sameJournal(
            checked.state,
            await owner.storage.readEpochState(owner.storage.scope),
          ) ||
          !active()) {
        throw StateError('Reviewed recovery changed.');
      }
    }

    await verify();
    if (!await owner.storage.claimRevisionRetry(
      owner.storage.scope,
      revisionId: revision.id,
      ticket: ticket,
      expectedBase: base,
      expectedPending: pending,
    )) {
      throw StateError('Recovery already claimed.');
    }
    // A failed check after the durable claim consumes the attempt.
    // Reverify rather than risking a write into a newly sealed generation.
    await _create(
      revision,
      recovery: (base: base, pending: pending, seen: seen, ticket: ticket),
    );
  }

  @override
  Future<void> create(SyncRevision revision) => _create(revision);

  Future<void> _create(
    SyncRevision revision, {
    ({String? base, String pending, Set<String> seen, String ticket})? recovery,
  }) async {
    final checked = await _verified({});
    final graph = checked.view.activeGraph;
    final pending = checked.state.pending;
    if (pending == null ||
        jsonDecode(pending)['revision'] != revision.raw ||
        revision.document.tenantId != tenantId ||
        revision.document.userId != user ||
        revision.parents.isEmpty ||
        !graph.ids.containsAll(revision.parents) ||
        !graph.canAppend(revision) ||
        !active()) {
      throw StateError('Unapproved epoch append.');
    }
    if (recovery != null &&
        (checked.state.base != recovery.base ||
            pending != recovery.pending ||
            graph.ids.length != recovery.seen.length ||
            !graph.ids.containsAll(recovery.seen) ||
            graph[revision.id] != null ||
            await owner.storage.readRevisionRetry(
                  owner.storage.scope,
                  revision.id,
                ) !=
                'skolary-revision-retry-v1:${recovery.ticket}:${SyncRevision.digest(pending)}')) {
      throw StateError('Reviewed recovery claim changed.');
    }
    if ((recovery != null || jsonDecode(pending)['kind'] == 'epochCarry') &&
        (graph.heads.length != revision.parents.length ||
            !graph.heads.toSet().containsAll(revision.parents) ||
            JStudiosV080Snapshot(
                  tables: await owner.repository.exportSyncTables(),
                ).fingerprint !=
                jsonDecode(pending)['local'] ||
            !RevisionEpochChain.sameJournal(
              checked.state,
              await owner.storage.readEpochState(owner.storage.scope),
            ) ||
            !active())) {
      throw StateError('Reviewed carry changed before dispatch.');
    }
    // A concurrent seal cannot be locked globally. Never claim success
    // without revalidating; preserve any already dispatched revision.
    if (checked.view.adoptedCount == 0) {
      await chain.origin.create(revision);
    } else {
      await chain.cloud.createSuccessor(
        checked.view.seals[checked.view.adoptedCount - 1],
        revision,
      );
    }
    final fresh = await _verified(graph.ids);
    if (fresh.view.activeGraph[revision.id]?.raw != revision.raw) {
      throw StateError('Epoch append unconfirmed.');
    }
  }
}

/// Account-safe façade: no unguarded transport or direct upload methods.
final class RevisionAccountReplica {
  RevisionAccountReplica._(this._owner);
  final RevisionAccountSyncPreview _owner;
  RevisionReplicaService get _service => _owner._replica!;

  Future<T> _run<T>(
    Future<T> Function() work,
    T blocked, {
    bool mutating = false,
  }) async {
    if (!_owner.active || _owner._archiving || _owner._replicaBusy) {
      return blocked;
    }
    _owner._replicaBusy = true;
    _owner._replicaMutating = mutating;
    try {
      return await _owner._operations.run(work, blocked);
    } finally {
      _owner._replicaBusy = false;
      _owner._replicaMutating = false;
    }
  }

  Future<RevisionReplicaResult> run() => !_owner.active
      ? Future.value(const RevisionReplicaResult(RevisionReplicaStatus.blocked))
      : _run(
          _service.run,
          const RevisionReplicaResult(RevisionReplicaStatus.paused),
          mutating: true,
        );
  Future<RevisionPendingReview> inspectPending() => _run(
    _service.inspectPending,
    const RevisionPendingReview(RevisionPendingStatus.busy),
  );
  Future<RevisionReplicaResult> retryPending({
    required String ticket,
    required Uint8List backup,
    required String password,
  }) => _run(
    () async {
      try {
        final plan = await SchoolBackupService(_owner.repository)
            .prepare(backup, password);
        if (!plan.unchanged || !_owner.active) {
          return const RevisionReplicaResult(RevisionReplicaStatus.blocked);
        }
        return await _service.retryPending(
          ticket: ticket,
          expectedLocalFingerprint: plan.currentFingerprint,
        );
      } catch (_) {
        return const RevisionReplicaResult(RevisionReplicaStatus.blocked);
      }
    },
    const RevisionReplicaResult(RevisionReplicaStatus.blocked),
    mutating: true,
  );

  Future<RevisionConflictReview?> previewConflict() =>
      _run<RevisionConflictReview?>(_service.previewConflict, null);
  Future<RevisionReplicaResult> resolveConflict({
    required String ticket,
    required Map<String, RevisionConflictChoice> choices,
  }) => _run(
    () => _service.resolveConflict(ticket: ticket, choices: choices),
    const RevisionReplicaResult(RevisionReplicaStatus.paused),
    mutating: true,
  );
}
