import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/data/sync/graph_client.dart';
import 'package:schul_manager_2/data/sync/revision_signed_url_policy.dart';

void main() {
  test(
    'signed file URL allowlist matches only exact approved host suffixes',
    () {
      for (final url in [
        'https://school-my.sharepoint.com/path?token=fixture',
        'https://fixture.files.1drv.com/path',
        'https://fixture.up.1drv.com/path',
        'https://onedrive.live.com/path',
        'https://storage.live.com/path',
      ]) {
        expect(RevisionSignedUrlPolicy.parse(url).toString(), url);
      }
      for (final url in [
        'https://sharepoint.com.attacker.invalid/path',
        'https://evilsharepoint.com/path',
        'https://school-my.sharepoint.com.:443/path',
        'https://graph.microsoft.com/path',
        'https://fixture.blob.core.windows.net/path',
        'https://127.0.0.1/path',
        'https://[::1]/path',
        'https://@fixture.files.1drv.com/path',
        'https://fixture.files.1drv.com/path#fragment',
        'http://fixture.files.1drv.com/path',
        'https://fixture.files.1drv.com:444/path',
        'https://fixture.files.1drv.com/${'a' * 17000}',
      ]) {
        expect(() => RevisionSignedUrlPolicy.parse(url), throwsFormatException);
      }
    },
  );

  for (final browser in [false, true]) {
    test('legacy signed host and redirect checks (browser=$browser)', () async {
      var writes = 0, downloads = 0, unexpected = 0;
      var downloadUrl = 'https://foreign.example.invalid/receive';
      var uploadUrl = 'https://foreign.example.invalid/receive';
      var redirectDownload = false;
      http.Response json(Object v, [int status = 200]) =>
          http.Response(jsonEncode(v), status);
      final client = MockClient((request) async {
        expect(request.followRedirects, isFalse);
        final uri = request.url;
        if (uri.host == 'graph.microsoft.com') {
          expect(request.headers['authorization'], 'Bearer fixture-token');
          if (uri.path.endsWith('/approot')) return json({'id': 'root'});
          if (request.method == 'POST') return json({'uploadUrl': uploadUrl});
          return json({
            'id': 'item',
            'eTag': '"v1"',
            'size': 2,
            '@microsoft.graph.downloadUrl': downloadUrl,
          });
        }
        expect(request.headers['authorization'], isNull);
        if (uri.host == 'fixture.files.1drv.com') {
          downloads++;
          return redirectDownload
              ? http.Response(
                  '',
                  302,
                  headers: {'location': 'https://foreign.example.invalid/'},
                )
              : http.Response('{}', 200);
        }
        if (uri.host == 'fixture.up.1drv.com') {
          writes++;
          return http.Response(
            '',
            307,
            headers: {'location': 'https://foreign.example.invalid/'},
          );
        }
        unexpected++;
        throw StateError('Unexpected fixture destination');
      });
      final graph = JStudiosV080GraphAppRoot(
        client: client,
        browserSignedUrlsOnly: browser,
      );
      try {
        await expectLater(
          graph.read('fixture-token'),
          throwsA(isA<JStudiosV080GraphException>()),
        );
        expect(downloads, 0);
        downloadUrl = 'https://fixture.files.1drv.com/read';
        redirectDownload = true;
        await expectLater(
          graph.read('fixture-token', forceFresh: true),
          throwsA(isA<JStudiosV080GraphException>()),
        );
        expect(downloads, 1);
        redirectDownload = false;
        final found = await graph.read('fixture-token', forceFresh: true);
        expect(found.file!.content, '{}');
        Future<void> upload() => graph.upload(
          token: 'fixture-token',
          rootId: found.rootId,
          previous: found.file,
          json: '{"next":true}',
        );
        await expectLater(upload(), throwsA(isA<JStudiosV080GraphException>()));
        expect(writes, 0);
        uploadUrl = 'https://fixture.up.1drv.com/write';
        await expectLater(upload(), throwsA(isA<JStudiosV080GraphException>()));
        expect(writes, 1);
        expect(unexpected, 0);
      } finally {
        graph.dispose();
        client.close();
      }
    });
  }

  test(
    'native Graph content fallback checks the redirect before any request',
    () async {
      var location = 'https://foreign.example.invalid/file';
      var signedReads = 0;
      final client = MockClient((request) async {
        expect(request.followRedirects, isFalse);
        if (request.url.host == 'graph.microsoft.com') {
          expect(request.headers['authorization'], 'Bearer fixture-token');
          if (request.url.path.endsWith('/approot')) {
            return http.Response('{"id":"root"}', 200);
          }
          if (request.url.path.endsWith('/content')) {
            return http.Response('', 302, headers: {'location': location});
          }
          return http.Response('{"id":"item","eTag":"v1","size":2}', 200);
        }
        expect(request.url.host, 'fixture.files.1drv.com');
        expect(request.headers['authorization'], isNull);
        signedReads++;
        return http.Response('{}', 200);
      });
      final graph = JStudiosV080GraphAppRoot(client: client);
      try {
        await expectLater(
          graph.read('fixture-token'),
          throwsA(isA<JStudiosV080GraphException>()),
        );
        expect(signedReads, 0);
        location = 'https://fixture.files.1drv.com/file';
        expect(
          (await graph.read('fixture-token', forceFresh: true)).file!.content,
          '{}',
        );
        expect(signedReads, 1);
      } finally {
        graph.dispose();
        client.close();
      }
    },
  );
}
