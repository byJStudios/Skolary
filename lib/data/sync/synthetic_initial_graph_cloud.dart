import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'graph_client.dart';
import 'synthetic_initial_graph_inventory.dart';
import 'synthetic_initial_legacy_publisher.dart';

/// Explicit in-process fixture operations only. No HTTP client, bearer token,
/// upload URL or production registration. The synchronous commit callback MUST
/// compare identity, drive/root and ALL children atomically before creating the
/// exact legacy filename, and reject every pre-existing child. It must not
/// replace or rename anything. A live Graph adapter is a separate project gate.
typedef FixtureCreateLegacy = bool Function({
  required InitialGraphIdentity identity,
  required String drive,
  required String root,
  required String raw,
});
typedef FixtureReadLegacy = Future<http.StreamedResponse> Function(
  Uri uri,
  String expectedEtag,
);

/// Bridges metadata inventory to the one-shot publisher in synthetic tests.
/// An incomplete or inconsistent read is always non-vacant and has no legacy
/// version. Metadata alone is never sufficient to confirm a published file.
class SyntheticInitialGraphCloud implements SyntheticInitialLegacyCloud {
  SyntheticInitialGraphCloud({
    required this.inventory,
    required this.readFixtureContent,
    required this.createFixture,
  });
  final SyntheticInitialGraphInventory inventory;
  final FixtureReadLegacy readFixtureContent;
  final FixtureCreateLegacy createFixture;

  bool _busy = false, _invalidated = false, _attempted = false;
  @override
  String get tenantId => inventory.identity.tenant;
  @override
  String get user => inventory.identity.user;
  @override
  bool get active {
    if (_invalidated) return false;
    try {
      if (!inventory.active() ||
          inventory.currentIdentity() != inventory.identity) {
        _invalidated = true;
      }
    } catch (_) {
      _invalidated = true;
    }
    return !_invalidated;
  }

  static const _blocked = InitialLegacyInventory(
    drive: '',
    root: '',
    legacy: null,
    hasRevisionEvidence: true,
  );

  void _requireActive() {
    if (!active) throw StateError('Fixture identity lease ended.');
  }

  Future<String> _readPinned(InitialGraphInventoryResult state) async {
    _requireActive();
    final metadata = state.legacy!;
    final uri = Uri(
      scheme: 'https',
      host: 'graph.microsoft.com',
      pathSegments: [
        'v1.0',
        'drives',
        state.drive!,
        'items',
        metadata.itemId,
        'content',
      ],
    );
    final clock = Stopwatch()..start();
    const deadline = Duration(seconds: 20);
    final response = await readFixtureContent(
      uri,
      metadata.etag,
    ).timeout(deadline);
    final bytes = <int>[];
    // Consume no more than the exact metadata length (and absolute limit).
    // Reject redirects and ambiguous or absent content version evidence.
    final headers = response.headers;
    final length = response.contentLength;
    final etag = headers['etag'];
    if (response.statusCode != 200 ||
        etag != metadata.etag ||
        metadata.size <= 0 ||
        metadata.size > JStudiosV080GraphAppRoot.maxBytes ||
        (length != null && length != metadata.size)) {
      final subscription = response.stream.listen((_) {});
      await subscription.cancel();
      throw StateError('Pinned fixture content not confirmed.');
    }
    final iterator = StreamIterator<List<int>>(response.stream);
    try {
      while (true) {
        _requireActive();
        final remaining = deadline - clock.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException('Fixture read deadline');
        }
        if (!await iterator.moveNext().timeout(remaining)) break;
        _requireActive();
        final chunk = iterator.current;
        if (chunk.length > metadata.size - bytes.length) {
          throw StateError('Fixture content exceeds pinned length.');
        }
        bytes.addAll(chunk);
      }
    } finally {
      await iterator.cancel();
    }
    _requireActive();
    if (bytes.length != metadata.size) {
      throw StateError('Truncated fixture content.');
    }
    final decoded = utf8.decode(bytes);
    // Dart strips a UTF-8 BOM while decoding. The receipt is based on the
    // raw text's UTF-8 bytes, so reject any non-identical round trip.
    final encoded = utf8.encode(decoded);
    if (encoded.length != bytes.length) {
      throw StateError('Fixture content is not byte-exact UTF-8.');
    }
    for (var i = 0; i < bytes.length; i++) {
      if (encoded[i] != bytes[i]) {
        throw StateError('Fixture content is not byte-exact UTF-8.');
      }
    }
    return decoded;
  }

  Future<InitialLegacyInventory> _inspect() async {
    _requireActive();
    final first = await inventory.inspect();
    _requireActive();
    if (first.status == InitialGraphInventoryStatus.blocked) return _blocked;
    final drive = first.drive!, root = first.root!;
    if (first.status == InitialGraphInventoryStatus.occupied) {
      return InitialLegacyInventory(
        drive: drive,
        root: root,
        legacy: null,
        hasRevisionEvidence: true,
      );
    }
    if (first.status == InitialGraphInventoryStatus.vacant) {
      return InitialLegacyInventory(
        drive: drive,
        root: root,
        legacy: null,
        hasRevisionEvidence: false,
      );
    }
    final raw = await _readPinned(first);
    final second = await inventory.inspect();
    _requireActive();
    if (second.status != InitialGraphInventoryStatus.legacyPresent ||
        second.drive != drive ||
        second.root != root ||
        second.legacy != first.legacy) {
      return _blocked;
    }
    final metadata = first.legacy!;
    return InitialLegacyInventory(
      drive: drive,
      root: root,
      legacy: (itemId: metadata.itemId, etag: metadata.etag, raw: raw),
      hasRevisionEvidence: false,
    );
  }

  @override
  Future<InitialLegacyInventory> inspect() async {
    if (_busy || !active) return _blocked;
    _busy = true;
    try {
      return await _inspect();
    } catch (_) {
      return _blocked;
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> createOnly({
    required String expectedDrive,
    required String expectedRoot,
    required String raw,
  }) async {
    if (_busy || _attempted || !active) {
      throw StateError('Fixture create unavailable.');
    }
    _busy = true;
    try {
      final state = await _inspect();
      if (!state.vacant ||
          state.drive != expectedDrive ||
          state.root != expectedRoot) {
        throw StateError('Fixture scope not vacant.');
      }
      final bytes = utf8.encode(raw);
      if (bytes.isEmpty || bytes.length > JStudiosV080GraphAppRoot.maxBytes) {
        throw StateError('Invalid fixture payload length.');
      }
      _requireActive();
      // One synchronous conditional mutation of in-process fixture state.
      // Set before dispatch, including on an exception or lost response.
      _attempted = true;
      final committed = createFixture(
        identity: inventory.identity,
        drive: expectedDrive,
        root: expectedRoot,
        raw: raw,
      );
      if (!committed) throw StateError('Fixture conditional create rejected.');
      _requireActive();
    } finally {
      _busy = false;
    }
  }
}
