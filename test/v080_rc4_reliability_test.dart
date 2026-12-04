import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/sync/graph_client.dart';
import 'package:schul_manager_2/data/sync/sync_service.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:crypto/crypto.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/settings/sync_panel.dart';

class _MemorySession implements MicrosoftSessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async {
    this.value = value;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

String _session(String id, String refresh) => jsonEncode(
  CachedMicrosoftSession(
    tenantId: MicrosoftAuthService.tenantId,
    userId: id,
    refreshToken: refresh,
  ).toJson(),
);

const _user = MicrosoftUser(
  id: 'test-user',
  tenantId: MicrosoftAuthService.tenantId,
  email: 'test@example.invalid',
  displayName: 'Test',
);

http.Response _metadata(String etag, int generation) => http.Response(
  jsonEncode({
    'id': 'item',
    'eTag': etag,
    'size': 2,
    '@microsoft.graph.downloadUrl':
        'https://fixture.files.1drv.com/download?generation=$generation',
  }),
  200,
);

String? _header(http.Request request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);

  test('Parallel same-account leases are independent and report committed writes only', () async {
    final root = await Directory.systemTemp.createTemp('jstudios_rc4_');
    final opened = <JStudiosSchoolRepository>[];
    addTearDown(() async {
      for (final repo in opened.reversed) {
        await repo.close();
      }
      await root.delete(recursive: true);
    });
    Future<JStudiosSchoolRepository> open(String user) async {
      final repo = await JStudiosSchoolRepository.open(
        tenantId: 'test-tenant',
        userId: user,
        rootDirectory: root.path,
        factory: ffi.databaseFactoryFfi,
      );
      opened.add(repo);
      return repo;
    }

    final pair = await Future.wait([open('a'), open('a')]);
    final monitor = pair[0];
    final editor = pair[1];
    final other = await open('b');
    var signals = 0;
    var otherSignals = 0;
    final listen = monitor.changes.listen((_) => signals++);
    final listenOther = other.changes.listen((_) => otherSignals++);
    addTearDown(listen.cancel);
    addTearDown(listenOther.cancel);
    final subject = await editor.addSubject('WI');
    await Future<void>.delayed(Duration.zero);
    expect(signals, 1);
    expect(otherSignals, 0);
    expect((await monitor.subjects()).single.id, subject);
    await expectLater(editor.addSubject('WI'), throwsA(anything));
    await Future<void>.delayed(Duration.zero);
    expect(signals, 1);
    final calendar = JStudiosV070Store(editor);
    await calendar.ensureDefaultTemplate();
    await calendar.ensureDefaultTemplate();
    await Future<void>.delayed(Duration.zero);
    expect(signals, 2); // Existing template is a read, not a change.
    final lease = await monitor.share();
    opened.add(lease);
    await editor.close();
    expect((await lease.subjects()).single.name, 'WI');
    expect(await other.subjects(), isEmpty);
    await lease.close();
    await monitor.close();
    final reopened = await open('a');
    expect((await reopened.subjects()).single.name, 'WI');
  });

  test(
    'ETag 304 skips download; changed ETag and token force fresh version',
    () async {
      var roots = 0;
      var downloads = 0;
      var version = 'v1';
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/special/approot')) {
          roots++;
          return http.Response('{"id":"root"}', 200);
        }
        if (request.url.host == 'graph.microsoft.com') {
          if (_header(request, 'If-None-Match') == version) {
            return http.Response('', 304);
          }
          return _metadata(version, 1);
        }
        downloads++;
        expect(_header(request, 'authorization'), isNull);
        return http.Response('{}', 200);
      });
      final graph = JStudiosV080GraphAppRoot(client: client);
      addTearDown(graph.dispose);
      addTearDown(client.close);
      expect((await graph.read('a')).file!.etag, 'v1');
      expect((await graph.read('a')).file!.etag, 'v1');
      expect(roots, 1);
      expect(downloads, 1);
      version = 'v2';
      expect((await graph.read('a')).file!.etag, 'v2');
      expect(downloads, 2);
      await graph.read('b');
      expect(roots, 2);
      expect(downloads, 3);
    },
  );

  test(
    'Aborted signed download obtains a new URL, not the stale address',
    () async {
      var generation = 0;
      final attempted = <String>[];
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/special/approot')) {
          return http.Response('{"id":"root"}', 200);
        }
        if (request.url.host == 'graph.microsoft.com') {
          if (_header(request, 'If-None-Match') == 'v1') {
            return http.Response('', 304);
          }
          return _metadata('v1', ++generation);
        }
        expect(_header(request, 'authorization'), isNull);
        final value = request.url.queryParameters['generation']!;
        attempted.add(value);
        if (value == '1') throw http.ClientException('aborted', request.url);
        return http.Response('{}', 200);
      });
      final graph = JStudiosV080GraphAppRoot(client: client);
      addTearDown(graph.dispose);
      addTearDown(client.close);
      expect((await graph.read('test')).file!.content, '{}');
      expect(attempted, ['1', '2']);
    },
  );

  test(
    'Network and parsing errors cannot disclose signed URLs or JSON bodies',
    () {
      final url = Uri.parse(
        'https://test.invalid/download?tempauth=private-secret',
      );
      final errors = <Object>[
        http.ClientException('aborted', url),
        FormatException('invalid document', '{"secret":"private-secret"}'),
        StateError('private-secret'),
        const FileSystemException('private-secret', 'private-path'),
      ];
      for (final error in errors) {
        final message = JStudiosV080SyncService.safeErrorMessage(error);
        expect(message, isNot(contains('private-secret')));
        expect(message, isNot(contains('https://')));
        expect(message.length, lessThan(200));
      }
    },
  );

  test('Access token is cached only with verified account and matching secure session', () async {
    final store = _MemorySession()..value = _session('test-user', 'refresh-0');
    var refreshes = 0;
    var identityChecks = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/token')) {
        refreshes++;
        return http.Response(
          jsonEncode({
            'access_token': 'test-access-$refreshes',
            'refresh_token': 'refresh-$refreshes',
            'expires_in': 3600,
          }),
          200,
        );
      }
      identityChecks++;
      return http.Response(
        jsonEncode({
          'id': 'test-user',
          'displayName': 'Test',
          'userPrincipalName': 'test@example.invalid',
        }),
        200,
      );
    });
    final auth = MicrosoftAuthService(sessionStore: store, client: client);
    addTearDown(auth.dispose);
    expect(await auth.graphAccessTokenFor(_user), 'test-access-1');
    expect(await auth.graphAccessTokenFor(_user), 'test-access-1');
    expect(refreshes, 1);
    expect(identityChecks, 1);
    auth.invalidateGraphToken();
    expect(await auth.graphAccessTokenFor(_user), 'test-access-2');
    store.value = _session('different-user', 'different-session');
    await expectLater(
      auth.graphAccessTokenFor(_user),
      throwsA(isA<MicrosoftSessionException>()),
    );
    expect(refreshes, 2);
  });

  test(
    'Snapshot fingerprint preserves canonical protocol and cannot become stale',
    () {
      final row = <String, Object?>{'name': 'WI', 'id': 1};
      final snapshot = JStudiosV080Snapshot(
        tables: {
          'subjects': [row],
        },
      );
      final legacy = sha256
          .convert(utf8.encode('{"subjects":[{"id":1,"name":"WI"}]}'))
          .toString();
      expect(snapshot.fingerprint, legacy);
      row['name'] = 'Changed outside snapshot';
      expect(snapshot.fingerprint, legacy);
      expect(snapshot.tables['subjects']!.single['name'], 'WI');
      expect(
        () => snapshot.tables['subjects']!.single['name'] = 'Wrong',
        throwsUnsupportedError,
      );
    },
  );

  test(
    'Conflict decision rejects changed local or cloud data and changed ETag',
    () {
      JStudiosV080Snapshot state(String name) => JStudiosV080Snapshot(
        tables: {
          'subjects': [
            {'id': 1, 'name': name},
          ],
        },
      );
      final local = state('local');
      final cloud = state('cloud');
      final preview = JStudiosV080SyncPreview(
        local: local,
        cloud: cloud,
        cloudAt: DateTime.utc(2026, 11, 18),
        cloudEtag: 'v1',
      );
      expect(preview.matches(local: local, cloud: cloud, etag: 'v1'), isTrue);
      expect(
        preview.matches(local: state('changed'), cloud: cloud, etag: 'v1'),
        isFalse,
      );
      expect(
        preview.matches(local: local, cloud: state('changed'), etag: 'v1'),
        isFalse,
      );
      expect(preview.matches(local: local, cloud: cloud, etag: 'v2'), isFalse);
    },
  );

  test(
    'Conflict action uses readable foreground for arbitrary accent colors',
    () {
      for (final color in const [
        Colors.black,
        Colors.white,
        Color(0xFF4274D5),
        Color(0xFF777777),
        Color(0xFF55DD99),
        Color(0xFF222244),
      ]) {
        final fg = JStudiosV080ConflictDialog.foregroundFor(color);
        final a = color.computeLuminance();
        final b = fg.computeLuminance();
        final ratio = a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5));
      }
    },
  );
}
