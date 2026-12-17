part of 'revision_probe_transport.dart';

/// Exact owner archive namespace, using the existing scoped Graph transport.
/// The only remotely written bytes are strictly parsed encrypted day blocks.
final class OwnerAnalyticsArchiveGraph implements AnalyticsArchiveCloud {
  OwnerAnalyticsArchiveGraph({
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
  }) : _graph = _RevisionGraphTransport(
         'skolary-analytics-archive-v1-',
         true,
         '',
         accountScoped: true,
         tenantId: identity.tenantId,
         user: identity.id,
         client: client,
         tokenProvider: tokenProvider,
         active: active,
       );

  static const _prefix = 'skolary-analytics-archive-v1-';
  final _RevisionGraphTransport _graph;
  bool _closed = false;
  void _active() {
    if (_closed) throw StateError('Archive transport closed');
    _graph._requireActive();
  }

  String _name(int day) {
    if (day < 1 || day > 999999) throw ArgumentError('Invalid archive day');
    return '$_prefix$day.json';
  }

  @override
  Future<Set<int>> listDays() async {
    _active();
    final items = await _graph._readCompleteInventory();
    _active();
    final days = <int>{};
    for (final item in items.entries) {
      if (!item.key.toLowerCase().startsWith(_prefix)) continue;
      final match = RegExp(
        r'^skolary-analytics-archive-v1-([1-9][0-9]{0,5})[.]json$',
      ).firstMatch(item.key);
      if (match == null ||
          item.value.size <= 0 ||
          item.value.size > analyticsArchiveMaxBytes ||
          !days.add(int.parse(match.group(1)!))) {
        throw const FormatException('Archive inventory mismatch');
      }
    }
    return days;
  }

  @override
  Future<AnalyticsArchiveDay?> read(int day) async {
    _active();
    final raw = await _graph._readNamed(await _graph._root(), _name(day));
    await _graph._scope();
    _active();
    return raw == null ? null : AnalyticsArchiveDay.decode(raw, day);
  }

  @override
  Future<AnalyticsArchiveDay> create(AnalyticsArchiveDay day) async {
    _active();
    if (day.empty) throw const FormatException('Empty archive day');
    final existing = await read(day.day);
    if (existing != null) return existing;
    try {
      await _graph._createNamed(_name(day.day), day.raw);
    } catch (_) {
      // Only a verified read of an existing competing immutable file can
      // resolve a create race. No unconditional overwrite or fallback.
      _active();
      final competing = await read(day.day);
      if (competing != null) return competing;
      rethrow;
    }
    final confirmed = await read(day.day);
    if (confirmed == null || confirmed.raw != day.raw) {
      throw StateError('Archive upload not verified');
    }
    return confirmed;
  }

  @override
  Future<void> remove(int day) async {
    _active();
    final root = await _graph._root();
    final item = await _graph._readNamedVersion(root, _name(day));
    if (item == null) return;
    AnalyticsArchiveDay.decode(item.raw, day);
    if (item.etag.isEmpty ||
        item.etag.length > 512 ||
        RegExp(r'[\r\n]').hasMatch(item.etag)) {
      throw const FormatException('Archive ETag');
    }
    await _graph._scope();
    _active();
    final response = await _graph._request(
      'DELETE',
      _graph._graph('me/drive/items/${Uri.encodeComponent(item.itemId)}'),
      graph: true,
      headers: {'If-Match': item.etag},
      maximumResponseBytes: 65536,
    );
    if (response.statusCode != 204 || await read(day) != null) {
      throw StateError('Archive removal not verified');
    }
  }

  @override
  void close() {
    _closed = true;
    _graph.revokeCredentials();
    _graph.clearCache();
  }
}
