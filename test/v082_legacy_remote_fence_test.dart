import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/data/sync/graph_client.dart';

class FenceCloud {
  bool manifest = false,
      freeze = false,
      lateOnSession = false,
      lateOnCommit = false;
  int? markerError;
  int legacyReads = 0, posts = 0, puts = 0;
  bool existing = true;
  late final client = MockClient((request) async {
    final path = request.url.path;
    http.Response json(Object value, [int code = 200]) =>
        http.Response(jsonEncode(value), code);
    if (request.url.host == 'fixture.up.1drv.com') {
      expect(request.headers.containsKey('authorization'), isFalse);
      puts++;
      if (lateOnCommit) manifest = true;
      return json({}, 201);
    }
    if (request.url.host == 'fixture.files.1drv.com') {
      expect(request.headers.containsKey('authorization'), isFalse);
      return http.Response('{"fixture":true}', 200);
    }
    expect(request.url.host, 'graph.microsoft.com');
    if (path.endsWith('/approot')) return json({'id': 'root-fixture'});
    if (path.endsWith('skolary-migration-v1.json') ||
        path.endsWith('skolary-migration-freeze-v1.json')) {
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      if (markerError != null) return json({}, markerError!);
      final exists = path.endsWith('skolary-migration-v1.json')
          ? manifest
          : freeze;
      // Content is deliberately malformed: existence alone must fence.
      return exists
          ? http.Response('not a valid manifest', 200)
          : json({}, 404);
    }
    if (request.method == 'POST') {
      posts++;
      if (lateOnSession) manifest = true;
      return json({'uploadUrl': 'https://fixture.up.1drv.com/fixture'});
    }
    if (path.endsWith('school-records-v080-v1.json')) {
      legacyReads++;
      if (!existing) return json({}, 404);
      if (request.headers['if-none-match'] == '"v1"') {
        return http.Response('', 304);
      }
      return json({
        'id': 'legacy-fixture',
        'eTag': '"v1"',
        'size': 16,
        '@microsoft.graph.downloadUrl':
            'https://fixture.files.1drv.com/fixture',
      });
    }
    throw StateError('Unexpected fixture request.');
  });
  JStudiosV080GraphAppRoot open() => JStudiosV080GraphAppRoot(
    client: client,
    browserSignedUrlsOnly: true,
    respectRevisionFence: true,
  );
}

void main() {
  test('remote migration and freeze markers block legacy reads before school content', () async {
    for (final freeze in [false, true]) {
      final cloud = FenceCloud()
        ..manifest = !freeze
        ..freeze = freeze;
      final graph = cloud.open();
      await expectLater(
        graph.read('fixture-token'),
        throwsA(isA<JStudiosV080GraphException>()),
      );
      expect(cloud.legacyReads, 0);
      expect(cloud.puts, 0);
      cloud.client.close();
    }
  });
  test('fresh marker lookup cannot be bypassed by cached snapshot or later disappearance', () async {
    final cloud = FenceCloud();
    final graph = cloud.open();
    expect((await graph.read('fixture-token')).file, isNotNull);
    final reads = cloud.legacyReads;
    cloud.manifest = true;
    await expectLater(
      graph.read('fixture-token'),
      throwsA(isA<JStudiosV080GraphException>()),
    );
    cloud.manifest = false;
    await expectLater(
      graph.read('fixture-token'),
      throwsA(isA<JStudiosV080GraphException>()),
    );
    expect(cloud.legacyReads, reads);
    cloud.client.close();
  });
  test(
    'unknown marker state blocks legacy access; only exact 404 permits it',
    () async {
      final cloud = FenceCloud()..markerError = 403;
      final graph = cloud.open();
      await expectLater(
        graph.read('fixture-token'),
        throwsA(isA<JStudiosV080GraphException>()),
      );
      expect(cloud.legacyReads, 0);
      cloud.markerError = null;
      cloud.existing = false;
      expect((await graph.read('fixture-token')).file, isNull);
      cloud.client.close();
    },
  );
  test(
    'seal between upload-session creation and PUT prevents actual mutation',
    () async {
      final cloud = FenceCloud();
      final graph = cloud.open();
      final state = await graph.read('fixture-token');
      cloud.lateOnSession = true;
      await expectLater(
        graph.upload(
          token: 'fixture-token',
          rootId: state.rootId,
          previous: state.file,
          json: '{"next":true}',
        ),
        throwsA(isA<JStudiosV080GraphException>()),
      );
      expect(cloud.posts, 1);
      expect(cloud.puts, 0);
      cloud.client.close();
    },
  );
  test(
    'seal during already dispatched PUT is not reported as successful',
    () async {
      final cloud = FenceCloud();
      final graph = cloud.open();
      final state = await graph.read('fixture-token');
      cloud.lateOnCommit = true;
      await expectLater(
        graph.upload(
          token: 'fixture-token',
          rootId: state.rootId,
          previous: state.file,
          json: '{"next":true}',
        ),
        throwsA(isA<JStudiosV080GraphException>()),
      );
      expect(cloud.puts, 1);
      await expectLater(
        graph.upload(
          token: 'fixture-token',
          rootId: state.rootId,
          previous: state.file,
          json: '{"next":true}',
        ),
        throwsA(isA<JStudiosV080GraphException>()),
      );
      expect(cloud.puts, 1);
      cloud.client.close();
    },
  );
}
