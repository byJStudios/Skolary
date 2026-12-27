import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/microsoft_user.dart';
import '../../core/product_analytics_archive.dart';
import '../../domain/signature_cloud_protocol.dart';
import '../../features/excuses/signature_v3_sync.dart';
import '../../domain/sync/snapshot_merge.dart';
import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/sync_revision.dart';
import 'revision_transport.dart';
import 'revision_signed_url_policy.dart';
import 'revision_genesis_transport.dart';
import 'synthetic_revision_genesis.dart';
import 'revision_startup_policy.dart';
import '../../domain/sync/revision_genesis_anchor.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../../domain/sync/revision_conflict_review.dart';
import '../../domain/sync/revision_replica_lineage.dart';
import '../../domain/sync/revision_legacy_drift_review.dart';
import '../../domain/sync/revision_history_checkpoint.dart';
import '../../domain/sync/revision_epoch_seal.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_migration_guard.dart';
import 'revision_migration_publisher.dart';
import 'revision_archive_publisher.dart';
import 'revision_epoch_publisher.dart';
import 'revision_epoch_chain.dart';
import '../backup/school_backup_service.dart';
import 'revision_session_lease.dart';
import 'revision_replica_service.dart';
import '../../domain/sync/profile_document.dart';
import '../../domain/sync/dashboard_preferences.dart';
import '../../core/user_profile.dart';
import 'profile_sync_service.dart';

part 'revision_account_sync_preview.dart';
part 'revision_genesis_probe_transport.dart';
part 'signature_v3_graph_transport.dart';
part 'profile_graph_transport.dart';
part 'owner_analytics_archive_graph.dart';

/// Test namespace only. An explicit nonce binds the logical synthetic
/// identity and every remotely addressed filename. Cannot target v080 data.
class RevisionProbeTransport extends _RevisionGraphTransport
    implements RevisionEpochCloud {
  RevisionProbeTransport({
    required this.nonce,
    required super.client,
    required super.token,
    required super.active,
  }) : super(
         'skolary-revision-probe-$nonce-',
         true,
         'skolary-migration-probe-$nonce.json',
         accountScoped: false,
         tenantId: tenant,
         user: 'synthetic-$nonce',
       ) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
      throw ArgumentError('Invalid revision probe.');
    }
  }

  /// Complete pinned inventory, using the same fail-closed Graph parser
  /// as genesis. Exposes metadata only, never signed URLs or credentials.
  Future<Map<String, ({String item, String etag, int size})>>
  readCompleteInventory() => _readCompleteInventory();

  final String nonce;
  static const tenant = 'synthetic-revision-probe';
  @override
  bool get allowsSyntheticBootstrap => true;
}

/// Unregistered, read-only account transport. The authenticated session owner
/// must supply a verified tenant/user and revoke active on account change.
/// No root creation, upload, deletion or local replica integration.
final class RevisionAccountReadTransport {
  RevisionAccountReadTransport({
    required MicrosoftUser identity,
    required http.Client client,
    required String token,
    required bool Function() active,
  }) : _inner = _RevisionGraphTransport(
         'skolary-revision-v1-',
         false,
         'skolary-migration-v1.json',
         accountScoped: true,
         tenantId: identity.tenantId,
         user: identity.id,
         client: client,
         token: token,
         active: active,
       );

  final _RevisionGraphTransport _inner;
  String get tenantId => _inner.tenantId;
  String get user => _inner.user;
  Future<SyncRevisionGraph> load({Set<String> previouslySeen = const {}}) =>
      _inner.load(previouslySeen: previouslySeen);
  Future<SyncRevision?> read(String id) => _inner.read(id);
  void clearCache() => _inner.clearCache();
}

class _RevisionGraphTransport
    implements
        RevisionMigrationCloud,
        RevisionArchiveCloud,
        RevisionFreezeCloud,
        RevisionEpochCloud {
  _RevisionGraphTransport(
    this._prefix,
    this._allowCreate,
    this._manifestName, {
    required this.accountScoped,
    required this.tenantId,
    required this.user,
    required this.client,
    this.token,
    Future<String> Function()? tokenProvider,
    required this.active,
  }) {
    if (tenantId.isEmpty ||
        user.isEmpty ||
        (token == null) == (tokenProvider == null) ||
        (token?.isEmpty ?? false)) {
      throw ArgumentError('Invalid revision session.');
    }
    if (tokenProvider != null) {
      if (!accountScoped) {
        throw ArgumentError('Renewable bearer requires account scope.');
      }
      _credentials = RevisionCredentialLease(
        acquire: tokenProvider,
        verify: (bearer) async {
          await _scope(bearer: bearer);
        },
        active: active,
      );
    }
  }

  /// Child namespace shares the original renewable token lease. The
  /// owning account revokes and drains it exactly once.
  _RevisionGraphTransport._child(_RevisionGraphTransport owner, this._prefix)
    : _allowCreate = owner._allowCreate,
      _manifestName = owner._manifestName,
      accountScoped = owner.accountScoped,
      tenantId = owner.tenantId,
      user = owner.user,
      client = owner.client,
      token = owner.token,
      active = owner.active {
    _credentials = owner._credentials;
  }
  ({
    String root,
    String? drive,
    int generation,
    Map<String, EpochInventoryVersion> versions,
  })?
  _completeInventory;

  Future<Map<String, ({String item, String etag, int size})>>
  _readCompleteInventory() async {
    _completeInventory = null;
    final generation = _cacheGeneration;
    final scope = await _scope();
    final inventory = await RevisionGenesisProbeTransport._scan(this, scope);
    if (!active() || generation != _cacheGeneration) {
      throw StateError('Inventory session ended.');
    }
    final versions = Map<String, EpochInventoryVersion>.unmodifiable(inventory);
    _completeInventory = (
      root: scope.root,
      drive: scope.drive,
      generation: generation,
      versions: versions,
    );
    return versions;
  }

  String get _epochPrefix => accountScoped
      ? 'skolary-epoch-v1-'
      : 'skolary-epoch-probe-${user.substring('synthetic-'.length)}-';
  void _requireEpochWrite() {
    _requireActive();
    if (!_allowCreate ||
        (accountScoped && !RevisionEpochPublisher.accountPreviewEnabled)) {
      throw UnsupportedError('Account epoch writes disabled.');
    }
  }

  String _sealName(String predecessor) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(predecessor)) {
      throw ArgumentError('Invalid epoch predecessor.');
    }
    return '${_epochPrefix}seal-$predecessor.json';
  }

  void _requireSealScope(RevisionEpochSeal seal) {
    if (seal.tenant != tenantId || seal.user != user) {
      throw StateError('Foreign epoch seal.');
    }
  }

  @override
  Future<RevisionEpochSeal?> readEpochSeal(String predecessor) async {
    final raw = await _readNamed(await _root(), _sealName(predecessor));
    await _scope();
    return raw == null
        ? null
        : RevisionEpochSeal.decode(
            raw,
            tenant: tenantId,
            user: user,
            predecessor: predecessor,
          );
  }

  @override
  Future<void> createEpochSeal(RevisionEpochSeal seal) async {
    _requireSealScope(seal);
    _requireEpochWrite();
    await _createNamed(_sealName(seal.predecessor), seal.encode());
  }

  // At most two child namespaces, each capped at 16 MiB of raw revision
  // content. A seal and pinned drive/root must still be freshly verified.
  final _cachedSuccessors = <String, _RevisionGraphTransport>{};
  int _cacheByteLimit = SyncRevisionGraph.maxHistoryBytes;
  Future<_RevisionGraphTransport> _successor(RevisionEpochSeal seal) async {
    _requireSealScope(seal);
    final generation = _cacheGeneration;
    final scope = await _scope();
    if ((await readEpochSeal(seal.predecessor))?.encode() != seal.encode()) {
      throw StateError('Epoch seal not verified.');
    }
    final cached = _cachedSuccessors[seal.id];
    if (cached != null &&
        cached._boundRoot == scope.root &&
        cached._boundDrive == scope.drive) {
      _requireActive();
      return cached;
    }
    cached?.clearCache();
    final transport = _RevisionGraphTransport._child(
      this,
      '$_epochPrefix${seal.successorRoot}-revision-',
    );
    transport._boundRoot = scope.root;
    transport._boundDrive = scope.drive;
    transport._cacheByteLimit = 16 * 1024 * 1024;
    _requireActive();
    if (generation == _cacheGeneration) {
      _cachedSuccessors.remove(seal.id);
      if (_cachedSuccessors.length >= RevisionEpochChain.maxTransitions) {
        _cachedSuccessors.remove(_cachedSuccessors.keys.first)?.clearCache();
      }
      _cachedSuccessors[seal.id] = transport;
    }
    return transport;
  }

  @override
  Future<SyncRevisionGraph> loadSuccessor(
    RevisionEpochSeal seal, {
    Set<String> previouslySeen = const {},
  }) async {
    final transport = await _successor(seal);
    final graph = await transport.load(previouslySeen: previouslySeen);
    await _scope();
    if ((await readEpochSeal(seal.predecessor))?.encode() != seal.encode()) {
      throw StateError('Epoch seal changed.');
    }
    if (graph.ids.isNotEmpty &&
        graph[seal.successorRoot]?.parents.isEmpty != true) {
      throw StateError('Foreign successor root.');
    }
    return graph;
  }

  @override
  Future<void> createSuccessor(
    RevisionEpochSeal seal,
    SyncRevision revision,
  ) async {
    _requireEpochWrite();
    final transport = await _successor(seal);
    final graph = await transport.load();
    if (graph.ids.isEmpty
        ? revision.id != seal.successorRoot || revision.parents.isNotEmpty
        : graph[seal.successorRoot]?.parents.isEmpty != true ||
              revision.parents.isEmpty && revision.id != seal.successorRoot ||
              !graph.ids.containsAll(revision.parents) ||
              !graph.canAppend(revision)) {
      throw StateError('Invalid successor revision.');
    }
    await transport.create(revision);
    await _scope();
    if ((await readEpochSeal(seal.predecessor))?.encode() != seal.encode()) {
      throw StateError('Epoch seal changed.');
    }
  }

  final bool _allowCreate, accountScoped;
  final String _prefix, _manifestName;
  String? _boundRoot, _boundDrive;
  Future<void> _loadTail = Future<void>.value();
  int _cacheGeneration = 0;
  // Session-local, bounded verified content cache. Signed URLs and tokens
  // are not stored in it. A fresh listing is still required each time.
  Map<String, ({String item, String etag, int size, SyncRevision revision})>
  _cache = {};
  String? _cacheRoot;
  String? _cacheDrive;
  final String? token;
  RevisionCredentialLease? _credentials;
  final http.Client client;
  Future<String> _bearer() async => token ?? await _credentials!.get();
  void revokeCredentials() => _credentials?.revoke();
  Future<void> drainCredentials() async => _credentials?.drain();
  @override
  final bool Function() active;
  @override
  final String tenantId, user;
  @override
  bool get allowsSyntheticBootstrap => false;
  String _name(String id) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw ArgumentError('Invalid revision ID.');
    }
    return '$_prefix$id.json';
  }

  Uri _graph(String path, [Map<String, String>? query]) =>
      Uri.parse('https://graph.microsoft.com/v1.0/$path')
          .replace(queryParameters: query);
  void _requireActive() {
    if (!active()) throw StateError('Revision session ended.');
  }

  Uri _signed(Object? raw) => RevisionSignedUrlPolicy.parse(raw);

  Future<http.Response> _request(
    String method,
    Uri uri, {
    bool graph = false,
    List<int>? bytes,
    Map<String, String> headers = const {},
    String? bearer,
    int maximumResponseBytes = SyncRevision.maxBytes,
  }) async {
    _requireActive();
    if (!_allowCreate && method != 'GET') {
      throw StateError('Revision transport is read-only.');
    }
    if (maximumResponseBytes < 0 ||
        maximumResponseBytes > SyncRevision.maxBytes ||
        (bytes != null && bytes.length > SyncRevision.maxBytes) ||
        headers.keys.any((name) => name.toLowerCase() == 'authorization')) {
      throw const FormatException('Invalid revision request bounds.');
    }
    if (!graph) RevisionSignedUrlPolicy.parse(uri.toString());
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers.addAll(headers);
    if (graph) {
      if (uri.host != 'graph.microsoft.com' ||
          uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty) {
        throw StateError('Unexpected Graph endpoint.');
      }
      final authorization = bearer ?? await _bearer();
      _requireActive();
      request.headers['Authorization'] = 'Bearer $authorization';
    }
    if (bytes != null) request.bodyBytes = bytes;
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 35));
    final result = <int>[];
    final iterator = StreamIterator<List<int>>(response.stream);
    final clock = Stopwatch()..start();
    const deadline = Duration(seconds: 90);
    try {
      final length = response.contentLength;
      if (response.statusCode >= 300 && response.statusCode < 400 ||
          (length != null && length > maximumResponseBytes)) {
        throw const FormatException('Unexpected redirect or response size.');
      }
      while (true) {
        _requireActive();
        final remaining = deadline - clock.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException('Revision response deadline.');
        }
        if (!await iterator.moveNext().timeout(remaining)) break;
        _requireActive();
        final part = iterator.current;
        if (part.length > maximumResponseBytes - result.length) {
          throw const FormatException('Oversized response.');
        }
        result.addAll(part);
      }
    } finally {
      await iterator.cancel();
    }
    _requireActive();
    return http.Response.bytes(
      result,
      response.statusCode,
      headers: response.headers,
    );
  }

  Map<String, dynamic> _object(http.Response response, Set<int> allowed) {
    if (!allowed.contains(response.statusCode)) {
      throw StateError('Revision HTTP ${response.statusCode}.');
    }
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid Graph response.');
    }
    return value;
  }

  String _field(Map<String, dynamic> data, String field) {
    final value = data[field];
    if (value is! String || value.isEmpty) {
      throw const FormatException('Missing Graph metadata.');
    }
    return value;
  }

  Future<({String root, String? drive})> _scope({String? bearer}) async {
    if (accountScoped) {
      final identity = _object(
        await _request(
          'GET',
          _graph('me', {r'$select': 'id'}),
          graph: true,
          bearer: bearer,
        ),
        {200},
      );
      if (identity['id'] != user) throw StateError('Foreign Graph identity.');
    }
    final metadata = _object(
      await _request(
        'GET',
        _graph('me/drive/special/approot'),
        graph: true,
        bearer: bearer,
      ),
      {200},
    );
    final root = _field(metadata, 'id');
    final reference = metadata['parentReference'];
    final rawDrive = reference is Map<String, dynamic>
        ? reference['driveId']
        : null;
    final drive = rawDrive is String && rawDrive.isNotEmpty ? rawDrive : null;
    if (accountScoped && drive == null) {
      throw StateError('Unverified account drive.');
    }
    if (_boundRoot != null && (_boundRoot != root || _boundDrive != drive)) {
      clearCache();
      throw StateError('Revision app-root scope changed.');
    }
    _boundRoot = root;
    _boundDrive = drive;
    return (root: root, drive: drive);
  }

  Future<String> _root() async => (await _scope()).root;
  Uri _namedMetadata(String root, String name) =>
      _graph('me/drive/items/${Uri.encodeComponent(root)}:/$name');

  Future<SyncRevision?> _read(
    String root,
    String id, {
    ({String item, String etag, int size})? listedVersion,
  }) async {
    final raw = (await _readNamedVersion(
      root,
      _name(id),
      listedVersion: listedVersion,
    ))?.raw;
    if (raw == null) return null;
    return SyncRevision.parse(
      raw,
      expectedId: id,
      tenant: tenantId,
      user: user,
      tables: JStudiosV080SafeMerger.keys.keys.toSet(),
    );
  }

  Future<String?> _readNamed(String root, String name) async =>
      (await _readNamedVersion(root, name))?.raw;

  Future<({String itemId, String etag, String raw})?> _readNamedVersion(
    String root,
    String name, {
    ({String item, String etag, int size})? listedVersion,
  }) async {
    final uri = _namedMetadata(root, name);
    final response = await _request('GET', uri, graph: true);
    if (response.statusCode == 404) return null;
    final meta = _object(response, {200});
    final item = _field(meta, 'id'), etag = _field(meta, 'eTag');
    final size = meta['size'];
    if (meta['name'] != name ||
        size is! int ||
        size <= 0 ||
        size > SyncRevision.maxBytes) {
      throw const FormatException('Unexpected revision metadata.');
    }
    _checkParent(meta, root);
    if (listedVersion != null &&
        (listedVersion.item != item ||
            listedVersion.etag != etag ||
            listedVersion.size != size)) {
      throw StateError('Revision listing changed before download.');
    }
    var download = meta['@microsoft.graph.downloadUrl'];
    if (download == null) {
      final details = _object(
        await _request(
          'GET',
          _graph('me/drive/items/${Uri.encodeComponent(item)}'),
          graph: true,
        ),
        {200},
      );
      _checkParent(details, root);
      if (details['id'] != item ||
          details['eTag'] != etag ||
          details['name'] != name ||
          details['size'] != size) {
        throw StateError('Revision changed.');
      }
      download = details['@microsoft.graph.downloadUrl'];
    }
    final content = await _request(
      'GET',
      _signed(download),
      maximumResponseBytes: size,
    );
    if (content.statusCode != 200 || content.bodyBytes.length != size) {
      throw StateError('Revision download incomplete.');
    }
    final after = _object(await _request('GET', uri, graph: true), {200});
    _checkParent(after, root);
    if (after['id'] != item ||
        after['eTag'] != etag ||
        after['name'] != name ||
        after['size'] != size) {
      throw StateError('Revision changed.');
    }
    final raw = utf8.decode(content.bodyBytes);
    final roundTrip = utf8.encode(raw);
    if (roundTrip.length != content.bodyBytes.length) {
      throw const FormatException('Revision is not byte-exact UTF-8.');
    }
    for (var i = 0; i < roundTrip.length; i++) {
      if (roundTrip[i] != content.bodyBytes[i]) {
        throw const FormatException('Revision is not byte-exact UTF-8.');
      }
    }
    return (itemId: item, etag: etag, raw: raw);
  }

  // Graph can omit parentReference in projected responses; when supplied,
  // conflicting parent/drive evidence must never be ignored.
  void _checkParent(Map<String, dynamic> metadata, String root) {
    final parent = metadata['parentReference'];
    if (parent == null) return;
    if (parent is! Map<String, dynamic> ||
        (parent.containsKey('id') && parent['id'] != root) ||
        (parent.containsKey('driveId') &&
            _boundDrive != null &&
            parent['driveId'] != _boundDrive)) {
      throw StateError('Foreign revision parent.');
    }
  }

  Future<SyncRevision?> read(String id) async {
    final revision = await _read(await _root(), id);
    if (accountScoped) await _scope();
    return revision;
  }

  /// No update/delete path exists. Existing content is accepted only if its
  /// exact ID and bytes validate. An uncertain final response remains
  /// uncertain; the publisher must reconcile by reading the same ID.
  @override
  Future<void> create(SyncRevision revision) async {
    if (!_allowCreate) throw StateError('Revision transport is read-only.');
    if (revision.document.tenantId != tenantId ||
        revision.document.userId != user) {
      throw StateError('Wrong probe identity.');
    }
    await _createNamed(_name(revision.id), revision.raw);
  }

  @override
  Future<RevisionMigrationAnchor?> readManifest() async {
    final raw = await _readNamed(await _root(), _manifestName);
    await _scope();
    return raw == null
        ? null
        : RevisionMigrationAnchor.decode(raw, tenant: tenantId, user: user);
  }

  @override
  Future<void> createManifest(RevisionMigrationAnchor anchor) async {
    if (anchor.tenant != tenantId || anchor.user != user) {
      throw StateError('Foreign migration manifest.');
    }
    await _createNamed(_manifestName, anchor.encode());
  }

  String get _freezeName => accountScoped
      ? 'skolary-migration-freeze-v1.json'
      : 'skolary-migration-freeze-probe-${user.substring('synthetic-'.length)}.json';

  @override
  Future<bool> hasFreezeWitness() async {
    // Metadata alone is sufficient to block, including malformed content.
    final root = await _root();
    final response = await _request(
      'GET',
      _namedMetadata(root, _freezeName),
      graph: true,
    );
    await _scope();
    if (response.statusCode == 404) return false;
    if (response.statusCode != 200) {
      throw StateError('Freeze witness uncertain.');
    }
    return true;
  }

  @override
  Future<void> createFreezeWitness(RevisionMigrationAnchor anchor) async {
    if (anchor.tenant != tenantId || anchor.user != user) {
      throw StateError('Foreign freeze witness.');
    }
    await _createNamed(
      _freezeName,
      jsonEncode({
        'format': 'skolary-migration-freeze-v1',
        'anchor': anchor.encode(),
      }),
    );
  }

  String _archiveName(String kind, String id) {
    if (!const {'revision', 'index'}.contains(kind) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw ArgumentError('Invalid archive ID.');
    }
    // A different prefix ensures copies are never interpreted as live heads.
    final prefix = accountScoped
        ? 'skolary-archive-v1-'
        : 'skolary-archive-probe-${user.substring('synthetic-'.length)}-';
    return '$prefix$kind-$id.json';
  }

  // Only metadata is retained, never an additional copy of archived
  // school records. A hit requires the current pinned inventory tuple AND
  // a fresh direct name lookup. A miss downloads byte-exact content.
  final _archiveProofs = <String, EpochInventoryVersion>{};

  Future<bool> matchesArchivedRevision(
    SyncRevision revision,
    EpochInventoryVersion listed,
  ) async {
    if (revision.document.tenantId != tenantId ||
        revision.document.userId != user ||
        listed.size != revision.byteLength) {
      return false;
    }
    final inventory = _completeInventory;
    final name = _archiveName('revision', revision.id);
    bool current() =>
        active() &&
        inventory != null &&
        identical(inventory.versions, _completeInventory?.versions) &&
        inventory.generation == _cacheGeneration &&
        inventory.root == _boundRoot &&
        inventory.drive == _boundDrive &&
        inventory.versions[name] == listed;
    // The complete listing is already identity/drive/root checked on both
    // ends. Each object still receives a direct lookup (and a cold download
    // with exact pre/post metadata). The caller must complete its final
    // inventory scan before granting any authority.
    if (!current()) return false;
    final root = inventory!.root;
    if (_archiveProofs[revision.id] == listed) {
      final response = await _request(
        'GET',
        _namedMetadata(root, name),
        graph: true,
      );
      if (response.statusCode == 404) {
        _archiveProofs.remove(revision.id);
        return false;
      }
      final meta = _object(response, {200});
      _checkParent(meta, root);
      if (meta['id'] != listed.item ||
          meta['eTag'] != listed.etag ||
          meta['size'] != listed.size ||
          meta['name'] != name) {
        _archiveProofs.remove(revision.id);
        return false;
      }
      return current();
    }
    _archiveProofs.remove(revision.id);
    final raw = await _readNamedVersion(root, name, listedVersion: listed);
    if (raw?.raw != revision.raw || !current()) {
      return false;
    }
    if (_archiveProofs.length >= 2 * SyncRevisionGraph.maxRevisions) {
      _archiveProofs.remove(_archiveProofs.keys.first);
    }
    _archiveProofs[revision.id] = listed;
    return true;
  }

  @override
  Future<SyncRevision?> readArchivedRevision(String id) async {
    final raw = await _readNamed(await _root(), _archiveName('revision', id));
    await _scope();
    if (raw == null) return null;
    return SyncRevision.parse(
      raw,
      expectedId: id,
      tenant: tenantId,
      user: user,
      tables: JStudiosV080SafeMerger.keys.keys.toSet(),
    );
  }

  @override
  Future<void> createArchivedRevision(SyncRevision revision) async {
    if (revision.document.tenantId != tenantId ||
        revision.document.userId != user) {
      throw StateError('Foreign archive revision.');
    }
    await _createNamed(_archiveName('revision', revision.id), revision.raw);
  }

  @override
  Future<RevisionHistoryCheckpoint?> readArchivedIndex(String id) async {
    final raw = await _readNamed(await _root(), _archiveName('index', id));
    await _scope();
    return raw == null
        ? null
        : RevisionHistoryCheckpoint.decode(
            raw,
            tenant: tenantId,
            user: user,
            expectedId: id,
          );
  }

  @override
  Future<void> createArchivedIndex(RevisionHistoryCheckpoint checkpoint) async {
    if (checkpoint.tenant != tenantId || checkpoint.user != user) {
      throw StateError('Foreign archive checkpoint.');
    }
    await _createNamed(
      _archiveName('index', checkpoint.id),
      checkpoint.encode(),
    );
  }

  Future<void> _createNamed(String name, String raw) async {
    if (!_allowCreate) throw StateError('Revision transport is read-only.');
    final bytes = utf8.encode(raw);
    if (bytes.isEmpty || bytes.length > SyncRevision.maxBytes) {
      throw const FormatException('Invalid revision upload size.');
    }
    final root = await _root();
    final previous = await _readNamed(root, name);
    if (previous != null) {
      if (previous != raw) throw StateError('Immutable file mismatch.');
      await _scope();
      return;
    }
    await _scope();
    final path =
        'me/drive/items/${Uri.encodeComponent(root)}:/$name:/createUploadSession';
    final session = _object(
      await _request(
        'POST',
        _graph(path),
        graph: true,
        headers: {'Content-Type': 'application/json'},
        bytes: utf8.encode(
          jsonEncode({
            'item': {'@microsoft.graph.conflictBehavior': 'fail'},
          }),
        ),
      ),
      {200, 201},
    );
    await _scope();
    final committed = await _request(
      'PUT',
      _signed(session['uploadUrl']),
      bytes: bytes,
      headers: {'Content-Range': 'bytes 0-${bytes.length - 1}/${bytes.length}'},
    );
    if (!{200, 201}.contains(committed.statusCode)) {
      throw StateError('Revision commit uncertain.');
    }
    final verified = await _readNamed(root, name);
    await _scope();
    if (verified != raw) {
      throw StateError('Revision not verified.');
    }
  }

  /// Complete bounded listing, filtered before any content is downloaded.
  /// Follow only the same app-root children endpoint; reject unexpected
  /// continuation formats rather than sending credentials to arbitrary URLs.
  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async {
    final previous = _loadTail;
    final done = Completer<void>();
    _loadTail = done.future;
    final seen = Set<String>.of(previouslySeen);
    try {
      await previous;
      return await _load(seen, _cacheGeneration);
    } finally {
      done.complete();
    }
  }

  Future<SyncRevisionGraph> _load(
    Set<String> previouslySeen,
    int generation,
  ) async {
    final scope = await _scope();
    final root = scope.root;
    final drive = scope.drive;
    final canonical = drive != null
        ? _graph(
            'drives/${Uri.encodeComponent(drive)}/items/${Uri.encodeComponent(root)}/children',
          )
        : null;
    final first = _graph(
      'me/drive/items/${Uri.encodeComponent(root)}/children',
      {r'$select': 'name,id,eTag,size', r'$top': '200'},
    );
    bool samePath(Uri a, Uri? b) {
      if (b == null || a.pathSegments.length != b.pathSegments.length) {
        return false;
      }
      for (var i = 0; i < a.pathSegments.length; i++) {
        if (a.pathSegments[i] != b.pathSegments[i]) return false;
      }
      return true;
    }

    Uri? page = first;
    final pages = <String>{}, ids = <String>{};
    final versions = <String, ({String item, String etag, int size})>{};
    final cacheMatches = _cacheRoot == root && _cacheDrive == drive;
    while (page != null) {
      if (pages.length >= 32 ||
          !pages.add(page.toString()) ||
          page.scheme != 'https' ||
          page.host != 'graph.microsoft.com' ||
          page.port != 443 ||
          page.userInfo.isNotEmpty ||
          page.hasFragment ||
          (!samePath(page, first) && !samePath(page, canonical))) {
        throw StateError('Unverified revision listing continuation.');
      }
      final data = _object(await _request('GET', page, graph: true), {200});
      final items = data['value'];
      if (items is! List) {
        throw const FormatException('Invalid revision listing.');
      }
      for (final item in items) {
        if (item is! Map<String, dynamic> || item['name'] is! String) {
          throw const FormatException('Invalid listed item.');
        }
        final name = item['name'] as String;
        if (!name.startsWith(_prefix)) continue;
        final match = RegExp(
          '^${RegExp.escape(_prefix)}([a-f0-9]{64})[.]json\$',
        ).firstMatch(name);
        if (match == null ||
            !ids.add(match.group(1)!) ||
            ids.length > SyncRevisionGraph.maxRevisions) {
          throw const FormatException('Invalid revision namespace.');
        }
        final itemId = item['id'], etag = item['eTag'], size = item['size'];
        if (itemId is String &&
            itemId.isNotEmpty &&
            etag is String &&
            etag.isNotEmpty &&
            size is int &&
            size > 0 &&
            size <= SyncRevision.maxBytes) {
          versions[match.group(1)!] = (item: itemId, etag: etag, size: size);
        }
      }
      final next = data['@odata.nextLink'];
      if (next != null && next is! String) {
        throw const FormatException('Invalid continuation.');
      }
      page = next == null ? null : Uri.tryParse(next as String);
      if (next != null && page == null) {
        throw const FormatException('Invalid continuation URL.');
      }
    }
    if (!ids.containsAll(previouslySeen)) {
      throw StateError('Revision listing regressed.');
    }
    final revisions = <SyncRevision>[];
    final nextCache =
        <
          String,
          ({String item, String etag, int size, SyncRevision revision})
        >{};
    var total = 0, cachedBytes = 0;
    for (final id in ids) {
      final version = versions[id];
      final cached = cacheMatches ? _cache[id] : null;
      final hit =
          version != null &&
          cached != null &&
          cached.item == version.item &&
          cached.etag == version.etag &&
          cached.size == version.size;
      final item = hit
          ? cached.revision
          : await _read(root, id, listedVersion: version);
      if (item == null) throw StateError('Listed revision disappeared.');
      final size = item.byteLength;
      total += size;
      // Only a cached or freshly verified metadata tuple can be reused.
      // Fresh path read must match the listing tuple, not just its hash.
      if (version != null && size != version.size) {
        throw StateError('Revision listing size changed during verification.');
      }
      if (version != null && cachedBytes + size <= _cacheByteLimit) {
        cachedBytes += size;
        nextCache[id] = (
          item: version.item,
          etag: version.etag,
          size: size,
          revision: item,
        );
      }
      if (total > SyncRevisionGraph.maxHistoryBytes) {
        throw StateError('Revision history exceeds preview limit.');
      }
      revisions.add(item);
    }
    final result = SyncRevisionGraph(
      revisions,
      tenant: tenantId,
      user: user,
      previouslySeen: previouslySeen,
    );
    if (accountScoped) await _scope();
    _requireActive();
    if (generation == _cacheGeneration) {
      _cacheRoot = root;
      _cacheDrive = drive;
      _cache = nextCache;
    }
    return result;
  }

  void clearCache() {
    for (final child in _cachedSuccessors.values) {
      child.clearCache();
    }
    _cachedSuccessors.clear();
    _archiveProofs.clear();
    _completeInventory = null;
    _cacheGeneration++;
    _cache = {};
    _cacheRoot = null;
    _cacheDrive = null;
  }
}

/// Account-scoped signature stream. Reuses the hardened Graph transport,
/// but does not expose school revision names, manifests or write APIs.
final class SignatureVaultGraphTransport implements SignatureCloudTransport {
  SignatureVaultGraphTransport({
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
  }) : _inner = _RevisionGraphTransport(
         _prefix,
         true,
         '',
         accountScoped: true,
         tenantId: identity.tenantId,
         user: identity.id,
         client: client,
         tokenProvider: tokenProvider,
         active: active,
       );

  static const _prefix = 'skolary-signatures-v2-r';
  final _RevisionGraphTransport _inner;
  SignatureCloudHead? _cached;
  String? _cachedEtag, _cachedItem;

  static String _name(int revision) {
    if (revision < 1 || revision > SignatureCloudHead.maxRevisions) {
      throw StateError('Signature revision limit');
    }
    return '$_prefix${revision.toString().padLeft(6, '0')}.json';
  }

  @override
  Future<SignatureCloudHead?> readHead({SignatureSyncMarker? previous}) async {
    final inventory = await _inner._readCompleteInventory();
    final root = await _inner._root();
    final versions = <int, ({String item, String etag, int size})>{};
    for (final e in inventory.entries) {
      if (!e.key.toLowerCase().startsWith(_prefix)) continue;
      final match = RegExp(r'^skolary-signatures-v2-r([0-9]{6})\.json$')
          .firstMatch(e.key);
      if (match == null) {
        throw const FormatException('Unknown signature revision name');
      }
      final revision = int.parse(match.group(1)!);
      if (revision < 1 ||
          revision > SignatureCloudHead.maxRevisions ||
          e.value.size <= 0 ||
          e.value.size > SyncRevision.maxBytes) {
        throw const FormatException('Invalid signature revision');
      }
      versions[revision] = e.value;
    }
    final count = versions.length;
    for (var i = 1; i <= count; i++) {
      if (!versions.containsKey(i)) throw StateError('Signature revision gap');
    }
    if (previous != null && previous.revision > count) {
      throw StateError('Signature cloud rolled back');
    }
    if (count == 0) return null;
    Future<SignatureCloudHead> load(int revision) async {
      final version = versions[revision]!;
      if (_cached?.revision == revision &&
          _cachedEtag == version.etag &&
          _cachedItem == version.item) {
        return _cached!;
      }
      final read = await _inner._readNamedVersion(
        root,
        _name(revision),
        listedVersion: version,
      );
      if (read == null) throw StateError('Signature revision disappeared');
      return SignatureCloudHead(revision, read.raw);
    }

    if (previous != null) {
      final old = await load(previous.revision);
      if (old.digest != previous.digest) {
        throw StateError('Signature history changed');
      }
    }
    final result = await load(count);
    await _inner._scope();
    _cached = result;
    _cachedEtag = versions[count]!.etag;
    _cachedItem = versions[count]!.item;
    return result;
  }

  @override
  Future<SignatureCloudHead> publish(
    SignatureCloudHead? expected,
    String encrypted,
  ) async {
    final fresh = await readHead();
    if (expected == null ? fresh != null : !expected.matches(fresh)) {
      throw StateError('Signature cloud changed');
    }
    final next = SignatureCloudHead((fresh?.revision ?? 0) + 1, encrypted);
    await _inner._createNamed(_name(next.revision), encrypted);
    // _createNamed verifies exact committed bytes. Never reuse a stale cache.
    _cached = null;
    _cachedEtag = null;
    _cachedItem = null;
    return next;
  }

  @override
  void close() {
    _cached = null;
    _cachedEtag = null;
    _cachedItem = null;
    _inner.revokeCredentials();
    _inner.clearCache();
  }
}
