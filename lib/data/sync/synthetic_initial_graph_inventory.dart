import 'dart:convert';

import 'package:http/http.dart' as http;

import 'graph_client.dart';

enum InitialGraphInventoryStatus { vacant, legacyPresent, occupied, blocked }

typedef InitialGraphIdentity = ({String tenant, String user});
typedef InitialGraphLegacyMetadata = ({String itemId, String etag, int size});
typedef _Scope = ({String drive, String root, int count});
typedef _Entry = ({String id, String name, String etag, int size, bool file});

class InitialGraphInventoryResult {
  const InitialGraphInventoryResult._(
    this.status, {
    this.drive,
    this.root,
    this.legacy,
  });
  final InitialGraphInventoryStatus status;
  final String? drive, root;
  final InitialGraphLegacyMetadata? legacy;
}

/// Fixture-only metadata inventory. No default client, token, upload API,
/// production registration or local write. The identity callback represents
/// the independently verified tenant/user lease, not an unverified JWT.
/// Microsoft may provision approot on its first live request; this prototype
/// must never be attached to a real account without separate review.
class SyntheticInitialGraphInventory {
  SyntheticInitialGraphInventory({
    required this.identity,
    required this.currentIdentity,
    required this.active,
    required this.get,
  }) {
    if (!identity.tenant.startsWith('synthetic-') ||
        !identity.user.startsWith('synthetic-') ||
        identity.tenant == 'synthetic-' ||
        identity.user == 'synthetic-') {
      throw ArgumentError('Fixture identity required.');
    }
  }

  final InitialGraphIdentity identity;
  final InitialGraphIdentity Function() currentIdentity;
  final bool Function() active;
  final Future<http.Response> Function(Uri) get;

  static const _select =
      'id,name,eTag,size,parentReference,file,folder,remoteItem,deleted,package';
  static const _maxPages = 32;
  static const _maxItems = 6400;
  static const _maxBody = 1024 * 1024;
  String? _drive, _root;
  bool _invalidated = false, _busy = false;

  void _requireActive() {
    if (_invalidated || !active() || currentIdentity() != identity) {
      _invalidated = true;
      throw StateError('Inventory identity lease ended.');
    }
  }

  Uri _graph(List<String> segments, [Map<String, String>? query]) => Uri(
    scheme: 'https',
    host: 'graph.microsoft.com',
    pathSegments: ['v1.0', ...segments],
    queryParameters: query,
  );

  Future<Map<String, dynamic>> _object(Uri uri) async {
    _requireActive();
    final response = await get(uri).timeout(const Duration(seconds: 20));
    _requireActive();
    if (response.statusCode != 200 || response.bodyBytes.length > _maxBody) {
      throw StateError('Inventory metadata unavailable.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid inventory metadata.');
    }
    return decoded;
  }

  String _field(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value is! String ||
        value.isEmpty ||
        value.length > 512 ||
        value.trim() != value ||
        value.codeUnits.any((unit) => unit < 32 || unit == 127)) {
      throw const FormatException('Invalid inventory field.');
    }
    return value;
  }

  String _id(Map<String, dynamic> data, String key) {
    final id = _field(data, key);
    if (id == '.' ||
        id == '..' ||
        id.contains('/') ||
        id.contains(String.fromCharCode(92)) ||
        id.contains('%') ||
        id.contains('?') ||
        id.contains('#')) {
      throw const FormatException('Invalid inventory identifier.');
    }
    return id;
  }

  Future<_Scope> _scope() async {
    final me = await _object(_graph(['me'], {r'$select': 'id'}));
    if (me['id'] != identity.user) {
      _invalidated = true;
      throw StateError('Foreign Graph identity.');
    }
    final item = await _object(_graph(['me', 'drive', 'special', 'approot']));
    final root = _id(item, 'id');
    final reference = item['parentReference'];
    final folder = item['folder'];
    if (reference is! Map<String, dynamic> ||
        folder is! Map<String, dynamic> ||
        item['file'] != null ||
        item['remoteItem'] != null ||
        item['deleted'] != null ||
        item['package'] != null) {
      throw const FormatException('Unverified app root.');
    }
    final drive = _id(reference, 'driveId');
    if (_root != null && (_root != root || _drive != drive)) {
      _invalidated = true;
      throw StateError('App root binding changed.');
    }
    _root = root;
    _drive = drive;
    final count = folder['childCount'];
    if (count is! int || count < 0 || count > _maxItems) {
      throw const FormatException('Unverified app root child count.');
    }
    return (drive: drive, root: root, count: count);
  }

  bool _samePath(Uri a, Uri b) {
    final x = a.pathSegments, y = b.pathSegments;
    if (x.length != y.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  }

  Uri _continuation(Object raw, Uri first, Uri canonical) {
    final next = raw is String && raw.length <= 16384
        ? Uri.tryParse(raw)
        : null;
    if (next == null ||
        next.scheme != 'https' ||
        next.host != 'graph.microsoft.com' ||
        next.port != 443 ||
        next.userInfo.isNotEmpty ||
        next.hasFragment ||
        (!_samePath(next, first) && !_samePath(next, canonical))) {
      throw StateError('Unverified inventory continuation.');
    }
    final params = next.queryParametersAll;
    if (params.values.any((values) => values.length != 1) ||
        params.keys.any(
          (key) => !const {
            r'$skiptoken',
            r'$skipToken',
            r'$select',
            r'$top',
          }.contains(key),
        )) {
      throw StateError('Unexpected inventory query.');
    }
    final skip = params[r'$skiptoken'] ?? params[r'$skipToken'];
    if (skip == null ||
        skip.single.isEmpty ||
        (params.containsKey(r'$skiptoken') &&
            params.containsKey(r'$skipToken')) ||
        (params.containsKey(r'$select') &&
            params[r'$select']!.single != _select) ||
        (params.containsKey(r'$top') && params[r'$top']!.single != '200')) {
      throw StateError('Unverified inventory continuation query.');
    }
    return next;
  }

  Future<List<_Entry>> _scan(_Scope scope) async {
    final first = _graph(
      ['me', 'drive', 'items', scope.root, 'children'],
      {r'$select': _select, r'$top': '200'},
    );
    final canonical = _graph([
      'drives',
      scope.drive,
      'items',
      scope.root,
      'children',
    ]);
    Uri? page = first;
    final pages = <String>{}, ids = <String>{}, names = <String>{};
    final entries = <_Entry>[];
    while (page != null) {
      if (pages.length >= _maxPages || !pages.add(page.toString())) {
        throw StateError('Inventory pagination limit or loop.');
      }
      final data = await _object(page);
      final items = data['value'];
      if (items is! List || items.length > 200) {
        throw const FormatException('Invalid inventory page.');
      }
      for (final item in items) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid inventory item.');
        }
        final id = _id(item, 'id');
        final name = _field(item, 'name');
        final etag = _field(item, 'eTag');
        final size = item['size'];
        final parent = item['parentReference'];
        if (!ids.add(id) ||
            !names.add(name.toLowerCase()) ||
            entries.length >= _maxItems ||
            id == scope.root ||
            parent is! Map<String, dynamic> ||
            parent['id'] != scope.root ||
            parent['driveId'] != scope.drive ||
            size is! int ||
            size < 0 ||
            item['deleted'] != null ||
            item['remoteItem'] != null) {
          throw const FormatException('Unverified inventory item.');
        }
        final file =
            item['file'] is Map<String, dynamic> &&
            item['folder'] == null &&
            item['package'] == null;
        entries.add((id: id, name: name, etag: etag, size: size, file: file));
      }
      final next = data['@odata.nextLink'];
      page = next == null ? null : _continuation(next, first, canonical);
    }
    if (entries.length != scope.count) {
      throw StateError('Inventory child count changed.');
    }
    entries.sort((a, b) => a.id.compareTo(b.id));
    return entries;
  }

  /// Two complete metadata scans plus three scope checks. This is only
  /// point-in-time evidence, never atomic proof that an account is new.
  /// Any unknown child blocks initialization; even an empty folder is not
  /// authorization to create a file. No content is fetched here.
  Future<InitialGraphInventoryResult> inspect() async {
    const blocked = InitialGraphInventoryResult._(
      InitialGraphInventoryStatus.blocked,
    );
    if (_busy) return blocked;
    _busy = true;
    try {
      final firstScope = await _scope();
      final first = await _scan(firstScope);
      final secondScope = await _scope();
      if (secondScope != firstScope) return blocked;
      final second = await _scan(secondScope);
      if (await _scope() != secondScope || first.length != second.length) {
        return blocked;
      }
      for (var i = 0; i < first.length; i++) {
        if (first[i] != second[i]) return blocked;
      }
      _requireActive();
      if (second.isEmpty) {
        return InitialGraphInventoryResult._(
          InitialGraphInventoryStatus.vacant,
          drive: secondScope.drive,
          root: secondScope.root,
        );
      }
      final item = second.length == 1 ? second.single : null;
      if (item != null &&
          item.name == JStudiosV080GraphAppRoot.fileName &&
          item.file &&
          item.size > 0 &&
          item.size <= JStudiosV080GraphAppRoot.maxBytes) {
        return InitialGraphInventoryResult._(
          InitialGraphInventoryStatus.legacyPresent,
          drive: secondScope.drive,
          root: secondScope.root,
          legacy: (itemId: item.id, etag: item.etag, size: item.size),
        );
      }
      return InitialGraphInventoryResult._(
        InitialGraphInventoryStatus.occupied,
        drive: secondScope.drive,
        root: secondScope.root,
      );
    } catch (_) {
      return blocked;
    } finally {
      _busy = false;
    }
  }
}
