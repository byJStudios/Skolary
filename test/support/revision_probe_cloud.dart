import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Synthetic Graph fixture shared by native tests and Chrome fixture.
/// No request is forwarded to the network.
class RevisionProbeCloud {
  RevisionProbeCloud(
    this.nonce, {
    this.accountUser,
    this.productionNamespace = false,
    this.genesisMode = false,
  });
  final String? accountUser;
  final bool productionNamespace;
  final bool genesisMode;
  String? loseResponseFor;
  String? rejectCommitFor;
  String rootId = root;
  String driveId = 'drive';
  int listingSizeAdjustment = 0;
  int listingPageSize = 2;
  final String nonce;
  static const root = 'root!fixture+scope';
  final files = <String, String>{};
  final attempts = <String, int>{};
  int requests = 0;
  int downloads = 0;
  final downloadsByFile = <String, int>{};
  bool omitListingVersions = false;
  bool omitLast = false;
  bool foreignContinuation = false;
  bool corruptDownload = false;
  bool changeMetadata = false;
  bool mutateAfterDownload = false;
  Future<void> Function()? beforePut;
  void Function(String file)? beforeNamedRead;
  bool rejectCommit = false;
  String? rejectFile;
  bool loseCommitResponse = false;
  bool omitSignedUrl = false;
  bool useCanonicalContinuation = false;
  String? metadataItemOverride,
      metadataParentOverride,
      downloadUrlOverride,
      uploadUrlOverride;
  String? downloadBodyOverride;
  bool redirectDownload = false;
  String get prefix => productionNamespace
      ? 'skolary-revision-v1-'
      : 'skolary-revision-probe-$nonce-';
  String name(String id) => '$prefix$id.json';
  String get manifestName => productionNamespace
      ? 'skolary-migration-v1.json'
      : 'skolary-migration-probe-$nonce.json';
  String get archivePrefix => productionNamespace
      ? 'skolary-archive-v1-'
      : 'skolary-archive-probe-$nonce-';
  String get freezeName => productionNamespace
      ? 'skolary-migration-freeze-v1.json'
      : 'skolary-migration-freeze-probe-$nonce.json';
  bool permitted(String file) =>
      file.startsWith(prefix) ||
      file.startsWith(archivePrefix) ||
      file.startsWith(
        productionNamespace
            ? 'skolary-epoch-v1-'
            : 'skolary-epoch-probe-$nonce-',
      ) ||
      file == manifestName ||
      file == freezeName ||
      (productionNamespace && file == 'school-records-v080-v1.json');
  http.Response response(Object data, [int status = 200]) => http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  Map<String, Object> metadata(String file) => {
    'id': metadataItemOverride ?? file,
    'name': file,
    'parentReference': {
      'id': metadataParentOverride ?? rootId,
      'driveId': driveId,
    },
    'eTag': changeMetadata ? '"changed"' : '"stable"',
    'size': utf8.encode(files[file]!).length,
    if (!omitSignedUrl)
      '@microsoft.graph.downloadUrl':
          downloadUrlOverride ?? 'https://fixture.files.1drv.com/$file',
  };
  late final client = MockClient((request) async {
    requests++;
    if (request.followRedirects) throw StateError('Redirects not allowed.');
    final uri = request.url;
    if (uri.host == 'graph.microsoft.com') {
      if (request.headers['authorization'] !=
          'Bearer synthetic-revision-token') {
        throw StateError('Missing fixture token.');
      }
      if (uri.path == '/v1.0/me') {
        return response({'id': accountUser});
      }
      if (uri.path.endsWith('/approot')) {
        return response({
          'id': rootId,
          'parentReference': {'driveId': driveId},
          if (genesisMode) 'folder': {'childCount': files.length},
        });
      }
      if (uri.path.endsWith('/children')) {
        if (request.method != 'GET') {
          throw StateError('Unexpected listing method.');
        }
        final sorted =
            files.keys
                .where((name) => name != 'school-records-v080-v1.json')
                .toList()
              ..sort();
        if (omitLast && sorted.isNotEmpty) sorted.removeLast();
        final all = genesisMode
            ? (files.keys.toList()..sort())
            : ['school-records-v080-v1.json', 'license-other.json', ...sorted];
        if (genesisMode && omitLast && all.isNotEmpty) all.removeLast();
        final offsetKey = genesisMode ? r'$skiptoken' : 'offset';
        final offset = int.tryParse(uri.queryParameters[offsetKey] ?? '0')!;
        final values = all
            .skip(offset)
            .take(listingPageSize)
            .map(
              (name) => {
                'name': name,
                'id': name,
                if (genesisMode)
                  'parentReference': {'id': rootId, 'driveId': driveId},
                if (genesisMode) 'file': <String, Object>{},
                if (files.containsKey(name) && !omitListingVersions)
                  'eTag': metadata(name)['eTag'],
                if (files.containsKey(name) && !omitListingVersions)
                  'size':
                      (metadata(name)['size'] as int) + listingSizeAdjustment,
              },
            )
            .toList();
        return response({
          'value': values,
          if (offset + listingPageSize < all.length)
            '@odata.nextLink': foreignContinuation
                ? 'https://other.example/children?offset=2'
                : (useCanonicalContinuation
                          ? Uri.https(
                              'graph.microsoft.com',
                              '/v1.0/drives/$driveId/items/$rootId/children',
                              {offsetKey: '${offset + listingPageSize}'},
                            )
                          : uri.replace(
                              queryParameters: {
                                offsetKey: '${offset + listingPageSize}',
                              },
                            ))
                      .toString(),
        });
      }
      final segments = uri.pathSegments;
      if (segments.length < 5) throw StateError('Unexpected endpoint.');
      if (request.method == 'GET' &&
          segments.length == 5 &&
          permitted(segments.last)) {
        final file = segments.last;
        final meta = metadata(file);
        return response({
          ...meta,
          '@microsoft.graph.downloadUrl':
              downloadUrlOverride ?? 'https://fixture.files.1drv.com/$file',
        });
      }
      if (segments[4] != '$rootId:') throw StateError('Wrong app-root path.');
      final file = segments[5].replaceFirst(RegExp(r':$'), '');
      if (!permitted(file)) {
        throw StateError('Non-probe file accessed.');
      }
      if (request.method == 'GET') {
        beforeNamedRead?.call(file);
        return files.containsKey(file)
            ? response(metadata(file))
            : response({}, 404);
      }
      if (file == 'school-records-v080-v1.json') {
        throw StateError('Legacy mutation is forbidden.');
      }
      if (request.method != 'POST' ||
          !uri.path.endsWith('/createUploadSession')) {
        throw StateError('Unexpected Graph mutation.');
      }
      if (jsonDecode(
            request.body,
          )['item']['@microsoft.graph.conflictBehavior'] !=
          'fail') {
        throw StateError('Unsafe replacement.');
      }
      if (files.containsKey(file)) return response({}, 409);
      return response({
        'uploadUrl': uploadUrlOverride ?? 'https://fixture.up.1drv.com/$file',
      });
    }
    if (request.headers.containsKey('authorization')) {
      throw StateError('Bearer leaked.');
    }
    final file = uri.pathSegments.single;
    if (!permitted(file)) throw StateError('Non-probe content.');
    if (uri.host == 'fixture.up.1drv.com') {
      if (request.method != 'PUT') {
        throw StateError('Unexpected upload method.');
      }
      attempts.update(file, (n) => n + 1, ifAbsent: () => 1);
      if (request.headers['content-range'] !=
          'bytes 0-${request.bodyBytes.length - 1}/${request.bodyBytes.length}') {
        throw StateError('Bad range.');
      }
      if (rejectCommit || rejectFile == file || rejectCommitFor == file) {
        return response({}, 404);
      }
      if (files.containsKey(file)) return response({}, 409);
      await beforePut?.call();
      if (files.containsKey(file)) return response({}, 409);
      files[file] = utf8.decode(request.bodyBytes);
      if (loseCommitResponse || loseResponseFor == file) {
        throw StateError('Lost commit response.');
      }
      return response({'id': file}, 201);
    }
    if (uri.host != 'fixture.files.1drv.com' || request.method != 'GET') {
      throw StateError('Unexpected content host.');
    }
    downloads++;
    downloadsByFile.update(file, (n) => n + 1, ifAbsent: () => 1);
    if (redirectDownload) {
      return http.Response(
        '',
        302,
        headers: {'location': 'https://foreign.example.invalid/'},
      );
    }
    final body = downloadBodyOverride ?? files[file]!;
    if (mutateAfterDownload) changeMetadata = true;
    return http.Response(
      corruptDownload ? ' ${body.substring(1)}' : body,
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}
