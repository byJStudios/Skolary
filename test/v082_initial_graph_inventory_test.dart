import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schul_manager_2/data/sync/synthetic_initial_graph_inventory.dart';

const identity = (tenant: 'synthetic-tenant', user: 'synthetic-user');
const legacyName = 'school-records-v080-v1.json';

Map<String, dynamic> item(
  String name, {
  String id = 'file-id',
  String drive = 'drive-id',
  String parent = 'root-id',
  String etag = 'v1',
  int size = 100,
  bool folder = false,
}) => {
  'id': id,
  'name': name,
  'eTag': etag,
  'size': size,
  'parentReference': {'id': parent, 'driveId': drive},
  if (folder) 'folder': <String, dynamic>{} else 'file': <String, dynamic>{},
};

class Fixture {
  InitialGraphIdentity current = identity;
  bool active = true;
  String me = identity.user, drive = 'drive-id', root = 'root-id';
  int scopeReads = 0, listingReads = 0;
  int? countOverride;
  int status = 200;
  List<Map<String, dynamic>> entries = [];
  List<Uri> calls = [];
  Object? Function(Fixture, Uri)? before;
  http.Response response(Object value, [int code = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(value)), code);

  Future<http.Response> get(Uri uri) async {
    calls.add(uri);
    expect(uri.scheme, 'https');
    expect(uri.host, 'graph.microsoft.com');
    final override = before?.call(this, uri);
    if (override is http.Response) return override;
    if (uri.path.endsWith('/me')) return response({'id': me});
    if (uri.path.endsWith('/special/approot')) {
      scopeReads++;
      return response({
        'id': root,
        'parentReference': {'driveId': drive},
        'folder': {'childCount': countOverride ?? entries.length},
      });
    }
    if (uri.path.endsWith('/children')) {
      listingReads++;
      return response({'value': entries}, status);
    }
    fail('Unexpected metadata endpoint: ${uri.path}');
  }

  SyntheticInitialGraphInventory reader() => SyntheticInitialGraphInventory(
    identity: identity,
    currentIdentity: () => current,
    active: () => active,
    get: get,
  );
}

void main() {
  test('empty complete stable root is point-in-time vacancy only', () async {
    final f = Fixture();
    final result = await f.reader().inspect();
    expect(result.status, InitialGraphInventoryStatus.vacant);
    expect(result.drive, 'drive-id');
    expect(result.root, 'root-id');
    expect(result.legacy, isNull);
    expect(f.scopeReads, 3);
    expect(f.listingReads, 2);
    expect(f.calls.length, 8);
  });
  test('real identity is rejected before any transport', () {
    final f = Fixture();
    expect(
      () => SyntheticInitialGraphInventory(
        identity: (tenant: 'tenant', user: 'user'),
        currentIdentity: () => f.current,
        active: () => true,
        get: f.get,
      ),
      throwsArgumentError,
    );
    expect(f.calls, isEmpty);
  });
  test(
    'only exact stable legacy metadata is reported, not its contents',
    () async {
      final f = Fixture()..entries = [item(legacyName)];
      final result = await f.reader().inspect();
      expect(result.status, InitialGraphInventoryStatus.legacyPresent);
      expect(result.legacy, (itemId: 'file-id', etag: 'v1', size: 100));
      expect(f.calls.every((uri) => !uri.path.endsWith('/content')), isTrue);
    },
  );
  for (final name in [
    'skolary-migration-v1.json',
    'skolary-migration-freeze-v1.json',
    'skolary-revision-v1-malformed.json',
    'skolary-archive-v1-unknown.json',
    'unknown.txt',
    'SCHOOL-RECORDS-V080-V1.JSON',
  ]) {
    test('any nonlegacy child blocks vacancy: $name', () async {
      final f = Fixture()..entries = [item(name)];
      expect(
        (await f.reader().inspect()).status,
        InitialGraphInventoryStatus.occupied,
      );
    });
  }
  test('legacy plus unknown child is occupied', () async {
    final f = Fixture()
      ..entries = [item(legacyName), item('unknown.txt', id: 'other')];
    expect(
      (await f.reader().inspect()).status,
      InitialGraphInventoryStatus.occupied,
    );
  });
  test('folder or invalid size at exact legacy filename is occupied', () async {
    for (final value in [
      item(legacyName, folder: true),
      item(legacyName, size: 0),
    ]) {
      final f = Fixture()..entries = [value];
      expect(
        (await f.reader().inspect()).status,
        InitialGraphInventoryStatus.occupied,
      );
    }
  });
  test('foreign Graph user permanently invalidates instance', () async {
    final f = Fixture()..me = 'foreign';
    final r = f.reader();
    expect((await r.inspect()).status, InitialGraphInventoryStatus.blocked);
    f.me = identity.user;
    expect((await r.inspect()).status, InitialGraphInventoryStatus.blocked);
    expect(f.calls.length, 1);
  });
  test('verified tenant switch invalidates without another request', () async {
    final f = Fixture();
    final r = f.reader();
    expect((await r.inspect()).status, InitialGraphInventoryStatus.vacant);
    final calls = f.calls.length;
    f.current = (tenant: 'synthetic-other', user: identity.user);
    expect((await r.inspect()).status, InitialGraphInventoryStatus.blocked);
    expect(f.calls.length, calls);
  });
  for (final changed in ['drive', 'root']) {
    test('changed binding blocks and is sticky: $changed', () async {
      final f = Fixture();
      final r = f.reader();
      expect((await r.inspect()).status, InitialGraphInventoryStatus.vacant);
      if (changed == 'drive') {
        f.drive = 'other-drive';
      } else {
        f.root = 'other-root';
      }
      expect((await r.inspect()).status, InitialGraphInventoryStatus.blocked);
      f.drive = 'drive-id';
      f.root = 'root-id';
      expect((await r.inspect()).status, InitialGraphInventoryStatus.blocked);
    });
  }
  test('scope count mismatch blocks even an empty listing', () async {
    final f = Fixture()..countOverride = 1;
    expect(
      (await f.reader().inspect()).status,
      InitialGraphInventoryStatus.blocked,
    );
  });
  test('foreign parent or drive, duplicate IDs and names block', () async {
    for (final values in [
      [item(legacyName, parent: 'other')],
      [item(legacyName, drive: 'other')],
      [item('a'), item('b')],
      [item('a'), item('A', id: 'other')],
    ]) {
      final f = Fixture()..entries = values;
      expect(
        (await f.reader().inspect()).status,
        InitialGraphInventoryStatus.blocked,
      );
    }
  });
  test('same-scope metadata changes between scans block', () async {
    final f = Fixture()..entries = [item(legacyName)];
    f.before = (f, uri) {
      if (uri.path.endsWith('/children') && f.listingReads == 1) {
        f.entries = [item(legacyName, etag: 'v2')];
      }
      return null;
    };
    expect(
      (await f.reader().inspect()).status,
      InitialGraphInventoryStatus.blocked,
    );
  });
  test('complete paginated inventory finds a later unknown artifact', () async {
    final f = Fixture()..countOverride = 1;
    f.before = (f, uri) {
      if (!uri.path.endsWith('/children')) return null;
      if (uri.queryParameters.containsKey(r'$skiptoken')) {
        return f.response({
          'value': [item('unknown.txt')],
        });
      }
      return f.response({
        'value': [],
        '@odata.nextLink': 'https://graph.microsoft.com/v1.0/drives/drive-id/items/root-id/children?%24skiptoken=next',
      });
    };
    expect(
      (await f.reader().inspect()).status,
      InitialGraphInventoryStatus.occupied,
    );
    expect(
      f.calls
          .where((uri) => uri.queryParameters.containsKey(r'$skiptoken'))
          .length,
      2,
    );
  });
  for (final next in [
    'https://evil.invalid/v1.0/drives/drive-id/items/root-id/children?%24skiptoken=x',
    'https://graph.microsoft.com/v1.0/drives/foreign/items/root-id/children?%24skiptoken=x',
    'https://graph.microsoft.com/v1.0/drives/drive-id/items/foreign/children?%24skiptoken=x',
    'https://graph.microsoft.com/v1.0/drives/drive-id/items/root-id/children?%24filter=false&%24skiptoken=x',
    'https://graph.microsoft.com/v1.0/drives/drive-id/items/root-id/children?%24skiptoken=x&%24skiptoken=y',
    'https://graph.microsoft.com/v1.0/drives/drive-id/items/root-id/children',
  ]) {
    test('unexpected continuation rejected before dispatch: $next', () async {
      final f = Fixture();
      f.before = (f, uri) => uri.path.endsWith('/children')
          ? f.response({'value': [], '@odata.nextLink': next})
          : null;
      expect(
        (await f.reader().inspect()).status,
        InitialGraphInventoryStatus.blocked,
      );
      expect(f.calls.length, 3);
    });
  }
  test('pagination loop blocks', () async {
    final f = Fixture();
    f.before = (f, uri) => uri.path.endsWith('/children')
        ? f.response({
            'value': [],
            '@odata.nextLink': 'https://graph.microsoft.com/v1.0/drives/drive-id/items/root-id/children?%24skiptoken=loop',
          })
        : null;
    expect(
      (await f.reader().inspect()).status,
      InitialGraphInventoryStatus.blocked,
    );
    expect(f.calls.length, 4);
  });
  for (final status in [302, 401, 403, 404, 429, 503]) {
    test('non-200 never means vacancy: $status', () async {
      final f = Fixture()..status = status;
      expect(
        (await f.reader().inspect()).status,
        InitialGraphInventoryStatus.blocked,
      );
    });
  }
  test(
    'revocation during request blocks and no more request is made',
    () async {
      final f = Fixture();
      f.before = (f, uri) {
        if (uri.path.endsWith('/children')) f.active = false;
        return null;
      };
      expect(
        (await f.reader().inspect()).status,
        InitialGraphInventoryStatus.blocked,
      );
      expect(f.calls.length, 3);
    },
  );
  test('parallel inspect cannot reuse an unfinished result', () async {
    final f = Fixture();
    final gate = Completer<void>();
    final r = SyntheticInitialGraphInventory(
      identity: identity,
      currentIdentity: () => f.current,
      active: () => f.active,
      get: (uri) async {
        await gate.future;
        return f.get(uri);
      },
    );
    final first = r.inspect();
    expect((await r.inspect()).status, InitialGraphInventoryStatus.blocked);
    gate.complete();
    expect((await first).status, InitialGraphInventoryStatus.vacant);
  });
}
