// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

part of 'revision_probe_transport.dart';

/// Strictly the profile document in the verified personal AppFolder.
/// No school/signature/revision writes and no generic file API are exposed.
/// Actual account activation is a separate integration/acceptance milestone.
final class ProfileGraphTransport implements ProfileTransport {
  ProfileGraphTransport({
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
    required bool conditionalWritesVerified,
  }) : this._(
         ProfileDocument.filename,
         identity: identity,
         client: client,
         tokenProvider: tokenProvider,
         active: active,
         conditionalWritesVerified: conditionalWritesVerified,
       );

  ProfileGraphTransport._(
    this._filename, {
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
    required this.conditionalWritesVerified,
  }) : _account = ProfileDocument.accountFor(identity),
       _graph = _RevisionGraphTransport(
         'skolary-profile-v1-',
         true,
         '',
         accountScoped: true,
         tenantId: identity.tenantId,
         user: identity.id,
         client: client,
         tokenProvider: tokenProvider,
         active: active,
       );

  ProfileGraphTransport._dashboard(ProfileGraphTransport parent)
    : _filename = 'skolary-dashboard-v1.json',
      _account = parent._account,
      conditionalWritesVerified = parent.conditionalWritesVerified,
      _graph = _RevisionGraphTransport._child(
        parent._graph,
        'skolary-dashboard-v1-',
      );

  // Shares the account and credential lease. Only the parent closes it.
  ProfileTransport dashboard() {
    _requireActive();
    if (_filename != ProfileDocument.filename) {
      throw StateError('Expected profile lease');
    }
    return ProfileGraphTransport._dashboard(this);
  }

  void _validate(String raw) {
    if (_filename == 'skolary-dashboard-v1.json') {
      DashboardPreferences.decode(raw, _account);
    } else {
      ProfileDocument.decode(raw, _account);
    }
  }

  final String _filename;
  final String _account;
  final _RevisionGraphTransport _graph;
  final bool conditionalWritesVerified;
  bool _closed = false;

  void _requireActive() {
    if (_closed) throw StateError('Profile session closed');
    _graph._requireActive();
  }

  Future<({String itemId, String etag, String raw})?> _read() async {
    _requireActive();
    final current = await _graph._readNamedVersion(
      await _graph._root(),
      _filename,
    );
    await _graph._scope();
    _requireActive();
    if (current != null) _validate(current.raw);
    return current;
  }

  ProfileRemote _remote(({String itemId, String etag, String raw}) item) =>
      (version: jsonEncode([item.itemId, item.etag]), raw: item.raw);

  @override
  Future<ProfileRemote?> read() async {
    final value = await _read();
    return value == null ? null : _remote(value);
  }

  @override
  Future<ProfileRemote> commit(ProfileRemote? expected, String raw) async {
    _requireActive();
    if (!conditionalWritesVerified) {
      throw StateError('Profile conditional writes not verified');
    }
    _validate(raw);
    final current = await _read();
    if (expected != (current == null ? null : _remote(current))) {
      throw const ProfileConflict();
    }
    if (current == null) {
      // Existing create helper uses conflictBehavior=fail and byte readback.
      // An uncertain response is not converted into a successful commit.
      await _graph._createNamed(_filename, raw);
    } else {
      final status = await _replace(current, raw);
      if (status == 409 || status == 412) {
        throw const ProfileConflict();
      }
      if (status != 200) {
        throw StateError('Profile replacement not confirmed');
      }
    }
    final confirmed = await _read();
    if (confirmed == null ||
        confirmed.raw != raw ||
        (current != null && confirmed.itemId != current.itemId)) {
      throw StateError('Profile commit not verified');
    }
    return _remote(confirmed);
  }

  Future<int> _replace(
    ({String itemId, String etag, String raw}) current,
    String raw,
  ) async {
    _requireActive();
    _validate(raw);
    if (current.etag.isEmpty ||
        current.etag.length > 512 ||
        RegExp(r'[\r\n]').hasMatch(current.etag)) {
      throw const FormatException('Invalid profile ETag');
    }
    await _graph._scope();
    _requireActive();
    final response = await _graph._request(
      'PUT',
      _graph._graph(
        'me/drive/items/${Uri.encodeComponent(current.itemId)}/content',
      ),
      graph: true,
      bytes: utf8.encode(raw),
      headers: {'Content-Type': 'application/json', 'If-Match': current.etag},
      maximumResponseBytes: 65536,
    );
    _requireActive();
    return response.statusCode;
  }

  @override
  void close() {
    _closed = true;
    _graph.revokeCredentials();
    _graph.clearCache();
  }
}

/// Explicit diagnostic with a random separate file; no production profile
/// namespace is available. Tests real provider If-Match, not just preflight.
final class ProfileGraphCapabilityProbe {
  ProfileGraphCapabilityProbe({
    required this.identity,
    required this.client,
    required this.tokenProvider,
    required this.active,
  });
  final MicrosoftUser identity;
  final http.Client client;
  final Future<String> Function() tokenProvider;
  final bool Function() active;

  Future<({bool staleRejected, bool raceRejected, bool cleaned})> run({
    required String nonce,
    required Uint8List syntheticPhoto,
  }) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce) || !active()) {
      throw ArgumentError('Invalid synthetic profile fixture');
    }
    final transport = ProfileGraphTransport._(
      'skolary-profile-probe-$nonce.json',
      identity: identity,
      client: client,
      tokenProvider: tokenProvider,
      active: active,
      conditionalWritesVerified: true,
    );
    final account = ProfileDocument.accountFor(identity);
    String raw(int revision) => ProfileDocument(
      account: account,
      profile: LocalUserProfile(
        displayName: 'Synthetic $revision',
        biography: 'Profile probe $nonce',
        country: revision == 0 ? 'DE' : 'LU',
      ),
      photo: revision == 0 ? syntheticPhoto : null,
    ).encode();
    final known = List.generate(5, raw);
    bool staleRejected = false, raceRejected = false, cleaned = false;
    try {
      if (await transport.read() != null) throw StateError('Fixture exists');
      await transport.commit(null, known[0]);
      final initial = await transport._read();
      if (initial == null || initial.raw != known[0]) {
        throw StateError('Fixture creation not verified');
      }
      try {
        await transport.commit(transport._remote(initial), known[1]);
        final updated = await transport._read();
        if (updated == null ||
            updated.raw != known[1] ||
            updated.itemId != initial.itemId ||
            updated.etag == initial.etag) {
          throw StateError('Profile replacement or photo deletion unverified');
        }
        final stale = await transport._replace(initial, known[2]);
        staleRejected = stale == 412 && await transport._read() == updated;
        if (staleRejected) {
          final statuses = await Future.wait([
            transport._replace(updated, known[3]),
            transport._replace(updated, known[4]),
          ]);
          final winner = await transport._read();
          raceRejected =
              statuses.where((s) => s == 200).length == 1 &&
              statuses.where((s) => s == 412).length == 1 &&
              winner != null &&
              winner.itemId == updated.itemId &&
              winner.raw == known[statuses[0] == 200 ? 3 : 4] &&
              winner.etag != updated.etag;
        }
      } finally {
        final current = await transport._read();
        if (current != null &&
            current.itemId == initial.itemId &&
            known.contains(current.raw)) {
          await transport._graph._scope();
          transport._requireActive();
          final result = await transport._graph._request(
            'DELETE',
            transport._graph._graph(
              'me/drive/items/${Uri.encodeComponent(current.itemId)}',
            ),
            graph: true,
            headers: {'If-Match': current.etag},
            maximumResponseBytes: 65536,
          );
          cleaned = result.statusCode == 204 && await transport.read() == null;
        }
      }
      return (
        staleRejected: staleRejected,
        raceRejected: raceRejected,
        cleaned: cleaned,
      );
    } finally {
      transport.close();
    }
  }
}
