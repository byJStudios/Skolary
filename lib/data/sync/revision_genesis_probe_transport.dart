part of 'revision_probe_transport.dart';

/// Synthetic nonce-scoped Graph transport. Uses the identical manifest slot
/// as the existing migration probe; never addresses a production manifest or
/// uploads a legacy snapshot. Requires a dedicated clean fixture AppRoot.
final class RevisionGenesisProbeTransport implements SyntheticGenesisCloud {
  RevisionGenesisProbeTransport({
    required String nonce,
    required http.Client client,
    required String token,
    required bool Function() active,
  }) : _inner = RevisionProbeTransport(
         nonce: nonce,
         client: client,
         token: token,
         active: active,
       );
  RevisionGenesisProbeTransport._account(this._inner) {
    if (!_inner.accountScoped || !_inner._allowCreate) {
      throw UnsupportedError('Account genesis transport unavailable.');
    }
  }

  final _RevisionGraphTransport _inner;
  @override
  String get tenantId => _inner.tenantId;
  @override
  String get user => _inner.user;
  @override
  bool Function() get active => _inner.active;
  @override
  bool get allowsSyntheticBootstrap => !_inner.accountScoped;
  static const _select =
      'name,id,eTag,size,parentReference,file,folder,remoteItem,deleted,package';

  static Future<Map<String, ({String item, String etag, int size})>> _scan(
    _RevisionGraphTransport inner,
    ({String root, String? drive}) scope,
  ) async {
    final drive = scope.drive;
    if (drive == null) throw StateError('Unverified genesis drive.');
    final folder = inner._object(
      await inner._request(
        'GET',
        inner._graph('me/drive/special/approot'),
        graph: true,
      ),
      {200},
    );
    final parent = folder['parentReference'];
    final facet = folder['folder'];
    if (folder['id'] != scope.root ||
        parent is! Map<String, dynamic> ||
        parent['driveId'] != drive ||
        facet is! Map<String, dynamic> ||
        facet['childCount'] is! int) {
      throw StateError('Unverified genesis root.');
    }
    final count = facet['childCount'] as int;
    if (count < 0 ||
        count > 6400 ||
        folder['file'] != null ||
        folder['remoteItem'] != null ||
        folder['deleted'] != null ||
        folder['package'] != null) {
      throw StateError('Unverified genesis inventory size.');
    }
    final first = inner._graph(
      'me/drive/items/${Uri.encodeComponent(scope.root)}/children',
      {r'$select': _select, r'$top': '200'},
    );
    final canonical = inner._graph(
      'drives/${Uri.encodeComponent(drive)}/items/${Uri.encodeComponent(scope.root)}/children',
    );
    bool samePath(Uri a, Uri b) =>
        jsonEncode(a.pathSegments) == jsonEncode(b.pathSegments);
    Uri? page = first;
    final seenPages = <String>{},
        seenItems = <String>{},
        seenNames = <String>{};
    final result = <String, ({String item, String etag, int size})>{};
    while (page != null) {
      if (seenPages.length >= 32 ||
          !seenPages.add(page.toString()) ||
          page.scheme != 'https' ||
          page.host != 'graph.microsoft.com' ||
          page.port != 443 ||
          page.userInfo.isNotEmpty ||
          page.hasFragment ||
          (!samePath(page, first) && !samePath(page, canonical))) {
        throw StateError('Unverified genesis continuation.');
      }
      final data = inner._object(
        await inner._request('GET', page, graph: true),
        {200},
      );
      final entries = data['value'];
      if (entries is! List || entries.length > 200) {
        throw const FormatException('Invalid genesis page.');
      }
      for (final entry in entries) {
        if (entry is! Map<String, dynamic>) {
          throw const FormatException('Invalid genesis item.');
        }
        final name = inner._field(entry, 'name'),
            item = inner._field(entry, 'id'),
            etag = inner._field(entry, 'eTag');
        final size = entry['size'], parent = entry['parentReference'];
        if (name.length > 512 ||
            name.trim() != name ||
            name.contains('/') ||
            name.contains(String.fromCharCode(92)) ||
            name.codeUnits.any((x) => x < 32 || x == 127) ||
            item == scope.root ||
            !seenItems.add(item) ||
            !seenNames.add(name.toLowerCase()) ||
            result.length >= 6400 ||
            size is! int ||
            size < 0 ||
            parent is! Map<String, dynamic> ||
            parent['id'] != scope.root ||
            parent['driveId'] != drive ||
            entry['file'] is! Map<String, dynamic> ||
            entry['folder'] != null ||
            entry['remoteItem'] != null ||
            entry['deleted'] != null ||
            entry['package'] != null) {
          throw const FormatException('Unverified genesis item.');
        }
        result[name] = (item: item, etag: etag, size: size);
      }
      final next = data['@odata.nextLink'];
      if (next == null) {
        page = null;
        continue;
      }
      if (next is! String ||
          next.length > 16384 ||
          !RegExp(r'^https://graph[.]microsoft[.]com(?::443)?/')
              .hasMatch(next)) {
        throw const FormatException('Invalid genesis continuation.');
      }
      final parsed = Uri.tryParse(next);
      if (parsed == null) {
        throw const FormatException('Invalid genesis continuation.');
      }
      final q = parsed.queryParametersAll;
      if (q.values.any((v) => v.length != 1) ||
          q.keys.any(
            (k) => !const {
              r'$skiptoken',
              r'$skipToken',
              r'$select',
              r'$top',
            }.contains(k),
          ) ||
          (q.containsKey(r'$skiptoken') && q.containsKey(r'$skipToken')) ||
          (q[r'$skiptoken'] ?? q[r'$skipToken'])?.single.isNotEmpty != true ||
          (q.containsKey(r'$select') && q[r'$select']!.single != _select) ||
          (q.containsKey(r'$top') && q[r'$top']!.single != '200')) {
        throw const FormatException('Unverified genesis continuation query.');
      }
      page = parsed;
    }
    if (result.length != count || await inner._scope() != scope) {
      throw StateError('Genesis inventory changed.');
    }
    return result;
  }

  bool _same(
    Map<String, ({String item, String etag, int size})> a,
    Map<String, ({String item, String etag, int size})> b,
  ) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  @override
  Future<GenesisInventory> inventory({
    Set<String> previouslySeen = const {},
  }) async {
    final scope = await _inner._scope();
    final generation = _inner._cacheGeneration;
    final listing = await _scan(_inner, scope);
    final manifestName = _inner._manifestName;
    final freezeName = _inner._freezeName;
    final regex = RegExp(
      '^${RegExp.escape(_inner._prefix)}([a-f0-9]{64})[.]json\$',
    );
    final sampleArchive = _inner._archiveName('revision', '0' * 64);
    final archivePrefix = sampleArchive.substring(
      0,
      sampleArchive.length - ('revision-'.length + 64 + '.json'.length),
    );
    final archiveRegex = RegExp(
      '^${RegExp.escape(archivePrefix)}(revision|index)-([a-f0-9]{64})[.]json\$',
    );
    final archiveNames = listing.keys.where(archiveRegex.hasMatch).toList();
    // Copies are not live revisions and must not create eligibility for a
    // fresh workspace with missing history. Validate their bytes separately
    // when an archive is reviewed, not during ordinary live sync.
    final archivesWithoutHistory =
        archiveNames.isNotEmpty &&
        (!listing.containsKey(manifestName) ||
            !listing.keys.any(regex.hasMatch));
    final malformedArchive = archiveNames.any((name) {
      final match = archiveRegex.firstMatch(name)!;
      final size = listing[name]!.size;
      return size <= 0 ||
          size >
              (match.group(1) == 'index' ? 128 * 1024 : SyncRevision.maxBytes);
    });
    // Recognize only bounded, linked successor namespaces. This is
    // structural classification, not proof of archive content or write
    // authority. Unknown or orphan objects never authorize genesis.
    final epochNames = listing.keys
        .where((name) => name.startsWith(_inner._epochPrefix))
        .toList();
    final validEpochNames = <String>{};
    if (epochNames.isNotEmpty &&
        listing.containsKey(manifestName) &&
        listing.keys.any(regex.hasMatch)) {
      final manifestVersion = await _inner._readNamedVersion(
        scope.root,
        manifestName,
        listedVersion: listing[manifestName],
      );
      if (manifestVersion == null) {
        throw StateError('Genesis manifest disappeared.');
      }
      final anchor = RevisionGenesisAnchor.decode(
        manifestVersion.raw,
        tenant: tenantId,
        user: user,
      );
      var predecessor = anchor.rootId;
      final roots = {predecessor};
      for (var hop = 0; hop < RevisionEpochChain.maxTransitions; hop++) {
        final sealName = _inner._sealName(predecessor);
        if (!listing.containsKey(sealName)) break;
        final version = await _inner._readNamedVersion(
          scope.root,
          sealName,
          listedVersion: listing[sealName],
        );
        if (version == null) throw StateError('Epoch seal disappeared.');
        final seal = RevisionEpochSeal.decode(
          version.raw,
          tenant: tenantId,
          user: user,
          predecessor: predecessor,
        );
        if (!roots.add(seal.successorRoot)) break;
        final prefix = '${_inner._epochPrefix}${seal.successorRoot}-revision-';
        final successorPattern = RegExp(
          '^${RegExp.escape(prefix)}([a-f0-9]{64})[.]json\$',
        );
        final names = epochNames
            .where(
              (name) =>
                  successorPattern.hasMatch(name) &&
                  listing[name]!.size > 0 &&
                  listing[name]!.size <= SyncRevision.maxBytes,
            )
            .toSet();
        final rootName = '$prefix${seal.successorRoot}.json';
        validEpochNames.add(sealName);
        if (!names.contains(rootName)) {
          // A seal without a successor is an interrupted transition.
          // Any non-root objects remain unexpected.
          break;
        }
        validEpochNames.addAll(names);
        predecessor = seal.successorRoot;
      }
    }
    final legacy = listing.keys.any(
      (name) => name.toLowerCase() == 'school-records-v080-v1.json',
    );
    final frozen = listing.keys.any(
      (name) => name.toLowerCase() == freezeName.toLowerCase(),
    );
    final unexpected =
        archivesWithoutHistory ||
        malformedArchive ||
        listing.keys.any(
          (name) =>
              name != manifestName &&
              name != freezeName &&
              name != 'school-records-v080-v1.json' &&
              !regex.hasMatch(name) &&
              !archiveRegex.hasMatch(name) &&
              !validEpochNames.contains(name),
        );
    String? manifest;
    final revisions = <SyncRevision>[];
    final cacheMatches =
        _inner._cacheRoot == scope.root && _inner._cacheDrive == scope.drive;
    final nextCache =
        <
          String,
          ({String item, String etag, int size, SyncRevision revision})
        >{};
    if (!legacy && !frozen && !unexpected) {
      if (listing.containsKey(manifestName)) {
        final v = await _inner._readNamedVersion(
          scope.root,
          manifestName,
          listedVersion: listing[manifestName],
        );
        if (v == null) throw StateError('Genesis manifest disappeared.');
        manifest = v.raw;
      }
      var total = 0;
      for (final name in listing.keys) {
        final match = regex.firstMatch(name);
        if (match == null) continue;
        final version = listing[name]!;
        if (revisions.length >= SyncRevisionGraph.maxRevisions ||
            version.size <= 0 ||
            version.size > SyncRevision.maxBytes ||
            total + version.size > SyncRevisionGraph.maxHistoryBytes) {
          throw StateError('Genesis history limit.');
        }
        final id = match.group(1)!;
        final cached = cacheMatches ? _inner._cache[id] : null;
        final hit =
            cached != null &&
            cached.item == version.item &&
            cached.etag == version.etag &&
            cached.size == version.size;
        final revision = hit
            ? cached.revision
            : await _inner._read(scope.root, id, listedVersion: version);
        if (revision == null) throw StateError('Genesis revision disappeared.');
        if (revision.byteLength != version.size) {
          throw StateError('Genesis revision size changed.');
        }
        total += revision.byteLength;
        nextCache[id] = (
          item: version.item,
          etag: version.etag,
          size: version.size,
          revision: revision,
        );
        revisions.add(revision);
      }
    }
    if (!_same(listing, await _scan(_inner, scope))) {
      throw StateError('Genesis listing changed.');
    }
    _inner._requireActive();
    final graph = SyncRevisionGraph(
      revisions,
      tenant: tenantId,
      user: user,
      previouslySeen: legacy || frozen || unexpected
          ? const {}
          : previouslySeen,
    );
    if (generation == _inner._cacheGeneration) {
      _inner._cacheRoot = scope.root;
      _inner._cacheDrive = scope.drive;
      _inner._cache = nextCache;
    }
    return GenesisInventory(
      drive: scope.drive!,
      root: scope.root,
      graph: graph,
      manifest: manifest,
      legacyPresent: legacy,
      unexpected: unexpected,
      frozen: frozen,
    );
  }

  void _requireAnchor(RevisionGenesisAnchor anchor) {
    if (anchor.tenant != tenantId || anchor.user != user) {
      throw StateError('Foreign genesis anchor.');
    }
  }

  @override
  Future<void> createGenesisManifest(RevisionGenesisAnchor anchor) async {
    _requireAnchor(anchor);
    final state = await inventory();
    if (!state.matches(anchor) || !state.vacant) {
      throw StateError('Genesis slot occupied.');
    }
    await _inner._createNamed(_inner._manifestName, anchor.encode());
  }

  @override
  Future<void> createGenesisFreeze(RevisionGenesisAnchor anchor) async {
    _requireAnchor(anchor);
    final scope = await _inner._scope();
    if (scope.drive != anchor.drive || scope.root != anchor.root) {
      throw StateError('Foreign genesis scope.');
    }
    await _inner._createNamed(
      _inner._freezeName,
      jsonEncode({
        'format': 'skolary-genesis-freeze-v1',
        'anchor': SyncRevision.digest(anchor.encode()),
      }),
    );
  }

  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    final state = await inventory(previouslySeen: previouslySeen);
    if (!state.clean) throw StateError('Genesis inventory blocked.');
    return state.graph;
  }

  @override
  Future<void> create(SyncRevision revision) async {
    final state = await inventory();
    if (!state.clean || state.manifest == null) {
      throw StateError('Genesis manifest missing.');
    }
    final anchor = RevisionGenesisAnchor.decode(
      state.manifest!,
      tenant: tenantId,
      user: user,
    );
    if (!state.matches(anchor) ||
        revision.document.tenantId != tenantId ||
        revision.document.userId != user) {
      throw StateError('Foreign genesis scope.');
    }
    if (state.graph.ids.isEmpty) {
      if (revision.parents.isNotEmpty ||
          anchor.reconstruct(revision.document.snapshot).raw != revision.raw) {
        throw StateError('Unexpected genesis root.');
      }
    } else if (!anchor.containsRoot(state.graph) ||
        revision.parents.isEmpty ||
        !state.graph.ids.containsAll(revision.parents) ||
        !state.graph.canAppend(revision)) {
      throw StateError('Unexpected genesis revision.');
    }
    await _inner.create(revision);
  }
}
