import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/platform/browser_appfolder_file_probe.dart';

const nonce = '1234567890abcdef1234567890abcdef';
const name = 'skolary-web-probe-$nonce.json';
const payload = '{"format":"skolary-synthetic-probe-v1","nonce":"$nonce"}';
const meta = {
  'id': 'item',
  'name': name,
  'eTag': 'v1',
  'size': 87,
  '@microsoft.graph.downloadUrl': 'https://fixture.files.1drv.com/signed',
};
http.Response jsonResponse(Object data, [int status = 200]) =>
    http.Response(jsonEncode(data), status);
void main() {
  test(
    'create-only synthetic roundtrip with no bearer on signed URLs',
    () async {
      var metadata = 0;
      final calls = <String>[];
      final client = MockClient((req) async {
        expect(req.followRedirects, isFalse);
        calls.add('${req.method} ${req.url.host}');
        if (req.url.host == 'graph.microsoft.com') {
          expect(req.headers['authorization'], 'Bearer fixture');
          if (req.url.path.endsWith('/approot')) {
            return jsonResponse({'id': 'root!id'});
          }
          expect(req.url.path, contains('root!id:'));
          expect(req.url.path, contains(name));
          expect(req.url.path, isNot(contains('school-records')));
          if (req.method == 'POST') {
            expect(
              jsonDecode(req.body)['item']['@microsoft.graph.conflictBehavior'],
              'fail',
            );
            return jsonResponse({
              'uploadUrl': 'https://fixture.up.1drv.com/signed',
            });
          }
          metadata++;
          if (metadata == 1) return http.Response('', 404);
          return jsonResponse({...meta, 'size': utf8.encode(payload).length});
        }
        expect(req.headers.containsKey('authorization'), isFalse);
        if (req.method == 'PUT') {
          expect(req.body, payload);
          expect(
            req.headers['content-range'],
            'bytes 0-${payload.length - 1}/${payload.length}',
          );
          return jsonResponse({'id': 'item'}, 201);
        }
        return http.Response(payload, 200);
      });
      expect(
        await BrowserAppFolderFileProbe(client).run('fixture', nonce: nonce),
        name,
      );
      expect(calls, [
        'GET graph.microsoft.com',
        'GET graph.microsoft.com',
        'POST graph.microsoft.com',
        'PUT fixture.up.1drv.com',
        'GET graph.microsoft.com',
        'GET fixture.files.1drv.com',
        'GET graph.microsoft.com',
      ]);
    },
  );
  test('existing file aborts before session or upload', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      expect(req.method, 'GET');
      return jsonResponse({'id': 'root'});
    });
    await expectLater(
      BrowserAppFolderFileProbe(client).run('fixture', nonce: nonce),
      throwsA(
        isA<AppFolderFileProbeException>().having(
          (e) => e.phase,
          'phase',
          'absence',
        ),
      ),
    );
    expect(calls, 2);
  });
  test('untrusted signed URL rejected without making request', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      if (calls == 1) return jsonResponse({'id': 'root'});
      if (calls == 2) return http.Response('', 404);
      return jsonResponse({
        'uploadUrl': 'https://user@fixture.up.1drv.com/signed',
      });
    });
    await expectLater(
      BrowserAppFolderFileProbe(client).run('fixture', nonce: nonce),
      throwsA(
        isA<AppFolderFileProbeException>().having(
          (e) => e.phase,
          'phase',
          'upload-url',
        ),
      ),
    );
    expect(calls, 3);
  });
  test('malformed nonce cannot access any cloud file', () async {
    final client = MockClient(
      (_) async => throw StateError('unexpected network'),
    );
    await expectLater(
      BrowserAppFolderFileProbe(client)
          .run('fixture', nonce: 'school-records-v080-v1'),
      throwsA(
        isA<AppFolderFileProbeException>().having(
          (e) => e.phase,
          'phase',
          'input',
        ),
      ),
    );
  });
  for (final full in [false, true]) {
    test(
      'read-only retry resolves missing path annotation via item ID (full=$full)',
      () async {
        final paths = <String>[];
        final client = MockClient((req) async {
          expect(req.method, 'GET');
          paths.add(req.url.path);
          if (req.url.host == 'fixture.files.1drv.com') {
            expect(req.headers.containsKey('authorization'), isFalse);
            return http.Response(payload, 200);
          }
          expect(req.headers['authorization'], 'Bearer fixture');
          if (req.url.path.endsWith('/approot')) {
            return jsonResponse({'id': 'root'});
          }
          if (req.url.path.endsWith('/items/item')) {
            if (req.url.queryParameters.containsKey(r'$select') && full) {
              return jsonResponse({'id': 'item'});
            }
            return jsonResponse({
              'id': 'item',
              'eTag': 'v1',
              '@microsoft.graph.downloadUrl':
                  'https://fixture.files.1drv.com/signed',
            });
          }
          return jsonResponse({
            'id': 'item',
            'name': name,
            'eTag': 'v1',
            'size': utf8.encode(payload).length,
          });
        });
        expect(
          await BrowserAppFolderFileProbe(client)
              .verifyExisting('fixture', nonce: nonce),
          name,
        );
        expect(
          paths.where((p) => p.endsWith('/items/item')).length,
          full ? 2 : 1,
        );
        expect(paths.any((p) => p.endsWith('/content')), isFalse);
      },
    );
  }
  test(
    'missing annotation after all metadata queries remains a safe failure',
    () async {
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.host, 'graph.microsoft.com');
        if (req.url.path.endsWith('/approot')) {
          return jsonResponse({'id': 'root'});
        }
        return jsonResponse({
          'id': 'item',
          'name': name,
          'eTag': 'v1',
          'size': utf8.encode(payload).length,
        });
      });
      await expectLater(
        BrowserAppFolderFileProbe(client)
            .verifyExisting('fixture', nonce: nonce),
        throwsA(
          isA<AppFolderFileProbeException>().having(
            (e) => e.phase,
            'phase',
            'download-url-missing',
          ),
        ),
      );
    },
  );
  test('changed item identity during URL discovery blocks download', () async {
    final client = MockClient((req) async {
      expect(req.url.host, 'graph.microsoft.com');
      if (req.url.path.endsWith('/approot')) {
        return jsonResponse({'id': 'root'});
      }
      if (req.url.path.endsWith('/items/item')) {
        return jsonResponse({
          'id': 'other',
          '@microsoft.graph.downloadUrl':
              'https://fixture.files.1drv.com/signed',
        });
      }
      return jsonResponse({
        'id': 'item',
        'name': name,
        'eTag': 'v1',
        'size': utf8.encode(payload).length,
      });
    });
    await expectLater(
      BrowserAppFolderFileProbe(client).verifyExisting('fixture', nonce: nonce),
      throwsA(
        isA<AppFolderFileProbeException>().having(
          (e) => e.phase,
          'phase',
          'download-address-version',
        ),
      ),
    );
  });
  for (final staleStatus in [412, 404, 201]) {
    test(
      'race probe verifies stale commit rejection, server rejects=$staleStatus',
      () async {
        String? contents;
        var version = 0;
        var sessions = 0;
        var staleAttempts = 0;
        final raceName = 'skolary-web-race-probe-$nonce.json';
        String tag() => '"v$version"';
        final client = MockClient((req) async {
          expect(req.followRedirects, isFalse);
          if (req.url.host == 'graph.microsoft.com') {
            expect(req.headers['authorization'], 'Bearer fixture');
            if (req.url.path.endsWith('/approot')) {
              return jsonResponse({'id': 'root'});
            }
            if (req.method == 'POST') {
              final conflict = jsonDecode(
                req.body,
              )['item']['@microsoft.graph.conflictBehavior'];
              if (sessions == 0) {
                expect(req.url.path, contains(raceName));
                expect(conflict, 'fail');
              } else {
                expect(
                  req.url.path,
                  endsWith('/items/item/createUploadSession'),
                );
                expect(req.headers['if-match'], '"v1"');
                expect(conflict, 'replace');
              }
              sessions++;
              return jsonResponse({
                'uploadUrl': 'https://fixture.up.1drv.com/$sessions',
              });
            }
            expect(req.url.path, contains(raceName));
            if (contents == null) return http.Response('', 404);
            return jsonResponse({
              'id': 'item',
              'name': raceName,
              'eTag': tag(),
              'size': utf8.encode(contents!).length,
              '@microsoft.graph.downloadUrl':
                  'https://fixture.files.1drv.com/signed',
            });
          }
          expect(req.headers.containsKey('authorization'), isFalse);
          if (req.method == 'PUT') {
            expect(req.url.host, 'fixture.up.1drv.com');
            if (req.url.path == '/3') {
              staleAttempts++;
              if (staleStatus != 201) return http.Response('', staleStatus);
            }
            contents = utf8.decode(req.bodyBytes);
            version++;
            return jsonResponse({'id': 'item'}, 201);
          }
          expect(req.url.host, 'fixture.files.1drv.com');
          return http.Response(contents!, 200);
        });
        final operation = BrowserAppFolderFileProbe(client)
            .runRace('fixture', nonce: nonce);
        if (staleStatus != 201) {
          final result = await operation;
          expect(result.name, raceName);
          expect(result.staleStatus, staleStatus);
          expect(jsonDecode(contents!)['writer'], 'first');
          expect(version, 2);
        } else {
          await expectLater(
            operation,
            throwsA(
              isA<AppFolderFileProbeException>().having(
                (e) => e.phase,
                'phase',
                'race-stale-write-accepted',
              ),
            ),
          );
          expect(jsonDecode(contents!)['writer'], 'stale-second');
        }
        expect(sessions, 3);
        expect(staleAttempts, 1);
      },
    );
  }
  for (final winning in [true, false]) {
    test(
      'historical race retry only reads and verifies exact winner ($winning)',
      () async {
        final raceName = 'skolary-web-race-probe-$nonce.json';
        final body = jsonEncode({
          'format': 'skolary-synthetic-race-v1',
          'nonce': nonce,
          'writer': winning ? 'first' : 'stale-second',
        });
        final client = MockClient((req) async {
          expect(req.method, 'GET');
          if (req.url.host == 'fixture.files.1drv.com') {
            expect(req.headers.containsKey('authorization'), isFalse);
            return http.Response(body, 200);
          }
          expect(req.url.host, 'graph.microsoft.com');
          if (req.url.path.endsWith('/approot')) {
            return jsonResponse({'id': 'root'});
          }
          expect(req.url.path, contains(raceName));
          return jsonResponse({
            'id': 'item',
            'name': raceName,
            'eTag': 'stable',
            'size': utf8.encode(body).length,
            '@microsoft.graph.downloadUrl':
                'https://fixture.files.1drv.com/signed',
          });
        });
        final operation = BrowserAppFolderFileProbe(client)
            .verifyExistingRace('fixture', nonce: nonce);
        if (winning) {
          expect(await operation, raceName);
        } else {
          await expectLater(
            operation,
            throwsA(isA<AppFolderFileProbeException>()),
          );
        }
      },
    );
  }
  test('404 alone never passes when the first version changed', () async {
    String? contents;
    var sessions = 0;
    var version = 0;
    final raceName = 'skolary-web-race-probe-$nonce.json';
    final client = MockClient((req) async {
      if (req.url.host == 'graph.microsoft.com') {
        if (req.url.path.endsWith('/approot')) {
          return jsonResponse({'id': 'root'});
        }
        if (req.method == 'POST') {
          return jsonResponse({
            'uploadUrl': 'https://fixture.up.1drv.com/${++sessions}',
          });
        }
        if (contents == null) return http.Response('', 404);
        return jsonResponse({
          'id': 'item',
          'name': raceName,
          'eTag': 'v$version',
          'size': utf8.encode(contents!).length,
          '@microsoft.graph.downloadUrl':
              'https://fixture.files.1drv.com/signed',
        });
      }
      if (req.method == 'PUT') {
        if (req.url.path == '/3') {
          version++;
          return http.Response('', 404);
        }
        contents = utf8.decode(req.bodyBytes);
        version++;
        return jsonResponse({'id': 'item'}, 201);
      }
      return http.Response(contents!, 200);
    });
    await expectLater(
      BrowserAppFolderFileProbe(client).runRace('fixture', nonce: nonce),
      throwsA(
        isA<AppFolderFileProbeException>().having(
          (e) => e.phase,
          'phase',
          'race-final-version',
        ),
      ),
    );
  });
}
