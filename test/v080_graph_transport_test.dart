import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/data/sync/graph_client.dart';

void main() {
  test(
    'Graph AppRoot read and conditional upload never leak bearer to upload URL',
    () async {
      var sessionSeen = false;
      var uploadSeen = false;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/special/approot')) {
          expect(
            request.headers.entries
                .firstWhere((e) => e.key.toLowerCase() == 'authorization')
                .value,
            'Bearer fake-access',
          );
          return http.Response(jsonEncode({'id': 'folder-id'}), 200);
        }
        if (request.method == 'GET' &&
            request.url.path.contains('folder-id:')) {
          return http.Response(
            jsonEncode({
              'id': 'item-id',
              'eTag': 'etag-v1',
              'size': 2,
              '@microsoft.graph.downloadUrl':
                  'https://fixture.sharepoint.com/download',
            }),
            200,
          );
        }
        if (request.url.host == 'fixture.sharepoint.com' &&
            request.url.path == '/download') {
          expect(
            request.headers.keys.any((k) => k.toLowerCase() == 'authorization'),
            isFalse,
          );
          return http.Response('{}', 200);
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/createUploadSession')) {
          expect(
            request.headers.entries
                .firstWhere((e) => e.key.toLowerCase() == 'if-match')
                .value,
            'etag-v1',
          );
          sessionSeen = true;
          return http.Response(
            jsonEncode({'uploadUrl': 'https://fixture.sharepoint.com/upload'}),
            200,
          );
        }
        if (request.url.host == 'fixture.sharepoint.com' &&
            request.url.path == '/upload') {
          expect(
            request.headers.keys.any((k) => k.toLowerCase() == 'authorization'),
            isFalse,
          );
          expect(
            request.headers.entries
                .firstWhere((e) => e.key.toLowerCase() == 'content-range')
                .value,
            'bytes 0-6/7',
          );
          uploadSeen = true;
          return http.Response(jsonEncode({'id': 'item-id'}), 201);
        }
        return http.Response('not found', 404);
      });
      final graph = JStudiosV080GraphAppRoot(client: client);
      final found = await graph.read('fake-access');
      expect(found.rootId, 'folder-id');
      expect(found.file!.etag, 'etag-v1');
      expect(found.file!.content, '{}');
      await graph.upload(
        token: 'fake-access',
        rootId: found.rootId,
        previous: found.file,
        json: '{"a":1}',
      );
      expect(sessionSeen, isTrue);
      expect(uploadSeen, isTrue);
      graph.dispose();
    },
  );
}
