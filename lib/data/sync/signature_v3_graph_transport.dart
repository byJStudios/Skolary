part of 'revision_probe_transport.dart';

/// Candidate transport, deliberately not wired into the production app until
/// Graph's conditional replacement semantics have been verified with a real
/// school AppFolder on every relevant platform.
final class SignatureV3GraphTransport implements SignatureV3Transport {
  SignatureV3GraphTransport({
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
    required this.conditionalWritesVerified,
  }) : _account = '${identity.tenantId}_${identity.id}',
       _inner = _SignatureV3FileAccess(identity, client, tokenProvider, active);

  final String _account;
  final _SignatureV3FileAccess _inner;
  final bool conditionalWritesVerified;

  @override
  Future<SignatureV3Remote?> read() async {
    final current = await _inner.read(SignatureV3Document.filename);
    if (current == null) return null;
    SignatureV3Document.decode(current.raw, _account);
    return _inner.remote(current);
  }

  @override
  Future<SignatureV3Remote> commit(
    SignatureV3Remote? expected,
    String raw,
  ) async {
    if (!conditionalWritesVerified) {
      throw StateError('Signature conditional writes not verified');
    }
    SignatureV3Document.decode(raw, _account);
    final current = await _inner.read(SignatureV3Document.filename);
    if (expected == null
        ? current != null
        : current == null || !expected.matches(_inner.remote(current))) {
      throw StateError('Signature cloud changed');
    }
    if (current == null) {
      await _inner.create(SignatureV3Document.filename, raw);
    } else {
      final status = await _inner.replace(current, raw);
      if (status != 200) {
        throw StateError('Signature conditional commit not confirmed');
      }
    }
    final fresh = await _inner.read(SignatureV3Document.filename);
    if (fresh == null ||
        fresh.raw != raw ||
        (current != null && fresh.itemId != current.itemId)) {
      throw StateError('Signature commit not verified');
    }
    return _inner.remote(fresh);
  }

  @override
  void close() => _inner.close();
}

typedef _SignatureV3GraphItem = ({String itemId, String etag, String raw});

/// Reuses the existing Graph account lease and byte-exact download checks.
/// It has no school-record write methods and accepts only V3 file names.
final class _SignatureV3FileAccess {
  _SignatureV3FileAccess(
    MicrosoftUser identity,
    http.Client client,
    Future<String> Function() tokenProvider,
    bool Function() active,
  ) : _graph = _RevisionGraphTransport(
        'skolary-signatures-v3-',
        true,
        '',
        accountScoped: true,
        tenantId: identity.tenantId,
        user: identity.id,
        client: client,
        tokenProvider: tokenProvider,
        active: active,
      );

  final _RevisionGraphTransport _graph;
  bool _closed = false;
  void _requireActive() {
    if (_closed) throw StateError('Signature session ended');
    _graph._requireActive();
  }

  void _checkName(String name) {
    if (name != SignatureV3Document.filename &&
        !RegExp(r'^skolary-signatures-v3-probe-[a-f0-9]{32}\.json$')
            .hasMatch(name)) {
      throw ArgumentError('Invalid signature namespace');
    }
  }

  Future<_SignatureV3GraphItem?> read(String name) async {
    _requireActive();
    _checkName(name);
    final value = await _graph._readNamedVersion(await _graph._root(), name);
    await _graph._scope();
    _requireActive();
    if (value != null &&
        utf8.encode(value.raw).length > SignatureV3Document.maxBytes) {
      throw const FormatException('Signature document too large');
    }
    return value;
  }

  SignatureV3Remote remote(_SignatureV3GraphItem item) => SignatureV3Remote(
    version: jsonEncode([item.itemId, item.etag]),
    raw: item.raw,
  );

  Future<void> create(String name, String raw) async {
    _requireActive();
    _checkName(name);
    if (utf8.encode(raw).length > SignatureV3Document.maxBytes) {
      throw const FormatException('Signature document too large');
    }
    await _graph._createNamed(name, raw);
    _requireActive();
  }

  Future<int> replace(_SignatureV3GraphItem expected, String raw) async {
    _requireActive();
    final bytes = utf8.encode(raw);
    if (bytes.isEmpty ||
        bytes.length > SignatureV3Document.maxBytes ||
        expected.etag.isEmpty ||
        expected.etag.length > 512 ||
        RegExp(r'[\r\n]').hasMatch(expected.etag)) {
      throw const FormatException('Invalid signature update');
    }
    await _graph._scope();
    _requireActive();
    final path =
        'me/drive/items/${Uri.encodeComponent(expected.itemId)}/content';
    final response = await _graph._request(
      'PUT',
      _graph._graph(path),
      graph: true,
      bytes: bytes,
      headers: {'Content-Type': 'application/json', 'If-Match': expected.etag},
      maximumResponseBytes: 65536,
    );
    _requireActive();
    return response.statusCode;
  }

  // Cleanup is intentionally only exposed to the synthetic capability probe.
  Future<void> deleteFixture(
    String name,
    _SignatureV3GraphItem expected,
  ) async {
    _requireActive();
    if (!RegExp(r'^skolary-signatures-v3-probe-[a-f0-9]{32}\.json$')
        .hasMatch(name)) {
      throw ArgumentError('Only synthetic signature fixture cleanup allowed');
    }
    final current = await read(name);
    if (current == null || current != expected) {
      throw StateError('Fixture changed');
    }
    final response = await _graph._request(
      'DELETE',
      _graph._graph('me/drive/items/${Uri.encodeComponent(expected.itemId)}'),
      graph: true,
      headers: {'If-Match': expected.etag},
      maximumResponseBytes: 65536,
    );
    if (response.statusCode != 204 || await read(name) != null) {
      throw StateError('Fixture cleanup not verified');
    }
  }

  void close() {
    _closed = true;
    _graph.revokeCredentials();
    _graph.clearCache();
  }
}

/// Explicit, synthetic-only live capability check. No real signature or school
/// record is read/written. Results expose status booleans, not identity or URLs.
final class SignatureV3GraphCapabilityProbe {
  SignatureV3GraphCapabilityProbe({
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
  }) : _inner = _SignatureV3FileAccess(identity, client, tokenProvider, active);
  final _SignatureV3FileAccess _inner;

  Future<({bool staleRejected, bool raceRejected, bool cleaned})> run({
    required String nonce,
  }) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
      throw ArgumentError('Invalid synthetic fixture nonce');
    }
    final name = 'skolary-signatures-v3-probe-$nonce.json';
    String raw(int revision) => jsonEncode({
      'format': 'skolary-signature-cas-probe-v1',
      'nonce': nonce,
      'revision': revision,
    });
    if (await _inner.read(name) != null) {
      throw StateError('Fixture already exists');
    }
    await _inner.create(name, raw(0));
    final initial = await _inner.read(name);
    if (initial == null || initial.raw != raw(0)) {
      throw StateError('Fixture creation unverified');
    }
    bool staleRejected = false, raceRejected = false, cleaned = false;
    try {
      final first = await _inner.replace(initial, raw(1));
      final updated = await _inner.read(name);
      if (first != 200 ||
          updated == null ||
          updated.itemId != initial.itemId ||
          updated.raw != raw(1) ||
          updated.etag == initial.etag) {
        throw StateError('Conditional fixture update unverified');
      }
      final stale = await _inner.replace(initial, raw(2));
      final afterStale = await _inner.read(name);
      staleRejected = stale == 412 && afterStale == updated;
      if (staleRejected) {
        final results = await Future.wait([
          _inner.replace(updated, raw(3)),
          _inner.replace(updated, raw(4)),
        ]);
        final winner = await _inner.read(name);
        final correct =
            results.where((s) => s == 200).length == 1 &&
            results.where((s) => s == 412).length == 1;
        raceRejected =
            correct &&
            winner != null &&
            winner.itemId == updated.itemId &&
            winner.raw == raw(results[0] == 200 ? 3 : 4) &&
            winner.etag != updated.etag;
      }
    } finally {
      // Only remove this exact synthetic fixture, and only if its content is
      // still one of our five known test payloads and its item id is unchanged.
      final current = await _inner.read(name);
      if (current != null &&
          current.itemId == initial.itemId &&
          List.generate(5, raw).contains(current.raw)) {
        await _inner.deleteFixture(name, current);
        cleaned = true;
      }
    }
    return (
      staleRejected: staleRejected,
      raceRejected: raceRejected,
      cleaned: cleaned,
    );
  }

  void close() => _inner.close();
}
