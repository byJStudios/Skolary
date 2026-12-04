import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

/// Isolated create-only probe. No native sync file or existing cloud file
/// may be addressed. All errors are reduced to non-secret phase/status codes.
class BrowserAppFolderFileProbe {
  BrowserAppFolderFileProbe(this.client);
  final http.Client client;
  static const _limit = 65536;

  static String newNonce() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Uri _graph(String path, [Map<String, String>? query]) =>
      Uri.parse('https://graph.microsoft.com/v1.0/$path')
          .replace(queryParameters: query);

  Uri _signed(Object? value, String phase) {
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.port != 443) {
      throw AppFolderFileProbeException(phase);
    }
    return uri;
  }

  Future<http.Response> _request(
    String phase,
    String method,
    Uri uri, {
    String? token,
    List<int>? bytes,
    Map<String, String> headers = const {},
  }) async {
    try {
      final request = http.Request(method, uri)..followRedirects = false;
      request.headers.addAll(headers);
      if (token != null) {
        if (uri.host != 'graph.microsoft.com' || token.isEmpty) {
          throw AppFolderFileProbeException(phase);
        }
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (bytes != null) request.bodyBytes = bytes;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      final body = await response.stream
          .fold<List<int>>([], (all, part) {
            if (all.length + part.length > _limit) {
              throw AppFolderFileProbeException(phase);
            }
            return all..addAll(part);
          })
          .timeout(const Duration(seconds: 30));
      return http.Response.bytes(
        body,
        response.statusCode,
        headers: response.headers,
      );
    } catch (error) {
      if (error is AppFolderFileProbeException) rethrow;
      throw AppFolderFileProbeException(phase);
    }
  }

  Map<String, dynamic> _object(
    http.Response response,
    String phase,
    Set<int> allowed,
  ) {
    if (!allowed.contains(response.statusCode)) {
      throw AppFolderFileProbeException(phase, response.statusCode);
    }
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map<String, dynamic>) return data;
    } catch (_) {}
    throw AppFolderFileProbeException(phase);
  }

  String _field(Map<String, dynamic> data, String key, String phase) {
    final value = data[key];
    if (value is String && value.isNotEmpty) return value;
    throw AppFolderFileProbeException(phase);
  }

  // Graph's documented browser endpoint uses the item ID. Some tenant
  // implementations omit annotations on path-based or projected metadata.
  // Never attempt an authenticated /content redirect in a browser.
  Future<Uri> _downloadAddress(
    String token,
    Map<String, dynamic> metadata,
    String itemId,
    String etag,
  ) async {
    final raw = metadata['@microsoft.graph.downloadUrl'];
    if (raw != null) return _signed(raw, 'download-url-invalid');
    final itemPath = 'me/drive/items/${Uri.encodeComponent(itemId)}';
    final direct = _object(
      await _request(
        'download-address-id',
        'GET',
        _graph(itemPath, {r'$select': 'id,@microsoft.graph.downloadUrl'}),
        token: token,
      ),
      'download-address-id',
      {200},
    );
    if (direct['id'] != itemId ||
        (direct['eTag'] != null && direct['eTag'] != etag)) {
      throw const AppFolderFileProbeException('download-address-version');
    }
    final selected = direct['@microsoft.graph.downloadUrl'];
    if (selected != null) return _signed(selected, 'download-url-invalid');
    final full = _object(
      await _request(
        'download-address-full',
        'GET',
        _graph(itemPath),
        token: token,
      ),
      'download-address-full',
      {200},
    );
    if (full['id'] != itemId || full['eTag'] != etag) {
      throw const AppFolderFileProbeException('download-address-version');
    }
    final value = full['@microsoft.graph.downloadUrl'];
    if (value == null) {
      throw const AppFolderFileProbeException('download-url-missing');
    }
    return _signed(value, 'download-url-invalid');
  }

  /// A fresh, random filename and fail-on-conflict upload session.
  /// The test file remains in AppFolder; no automatic deletion is performed.
  Future<String> run(String token, {required String nonce}) async =>
      (await _createFixture(token, nonce: nonce, race: false)).name;

  Future<({String name, Uri metadataUri, String id, String etag})>
  _createFixture(
    String token, {
    required String nonce,
    required bool race,
  }) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
      throw const AppFolderFileProbeException('input');
    }
    final name = race
        ? 'skolary-web-race-probe-$nonce.json'
        : 'skolary-web-probe-$nonce.json';
    final payload = utf8.encode(
      jsonEncode({'format': 'skolary-synthetic-probe-v1', 'nonce': nonce}),
    );
    final folder = _object(
      await _request(
        'root',
        'GET',
        _graph('me/drive/special/approot'),
        token: token,
      ),
      'root',
      {200},
    );
    final root = _field(folder, 'id', 'root');
    final path = 'me/drive/items/${Uri.encodeComponent(root)}:/$name';
    final metadataUri = _graph(path, {
      r'$select': 'id,name,eTag,size,@microsoft.graph.downloadUrl',
    });
    final absent = await _request('absence', 'GET', metadataUri, token: token);
    if (absent.statusCode != 404) {
      throw AppFolderFileProbeException('absence', absent.statusCode);
    }
    final session = _object(
      await _request(
        'session',
        'POST',
        _graph('$path:/createUploadSession'),
        token: token,
        headers: {'Content-Type': 'application/json'},
        bytes: utf8.encode(
          jsonEncode({
            'item': {'@microsoft.graph.conflictBehavior': 'fail'},
          }),
        ),
      ),
      'session',
      {200, 201},
    );
    final upload = _signed(session['uploadUrl'], 'upload-url');
    final committed = _object(
      await _request(
        'upload',
        'PUT',
        upload,
        bytes: payload,
        headers: {
          'Content-Range': 'bytes 0-${payload.length - 1}/${payload.length}',
        },
      ),
      'upload',
      {200, 201},
    );
    final itemId = _field(committed, 'id', 'upload');
    final verified = await _verifyFile(
      token,
      metadataUri,
      name,
      payload,
      expectedItemId: itemId,
    );
    return (name: name, metadataUri: metadataUri, id: itemId, etag: verified);
  }

  Future<String> verifyExisting(String token, {required String nonce}) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
      throw const AppFolderFileProbeException('input');
    }
    final name = 'skolary-web-probe-$nonce.json';
    final payload = utf8.encode(
      jsonEncode({'format': 'skolary-synthetic-probe-v1', 'nonce': nonce}),
    );
    final folder = _object(
      await _request(
        'root',
        'GET',
        _graph('me/drive/special/approot'),
        token: token,
      ),
      'root',
      {200},
    );
    final root = _field(folder, 'id', 'root');
    final uri = _graph('me/drive/items/${Uri.encodeComponent(root)}:/$name', {
      r'$select': 'id,name,eTag,size,@microsoft.graph.downloadUrl',
    });
    await _verifyFile(token, uri, name, payload);
    return name;
  }

  Future<String> _verifyFile(
    String token,
    Uri metadataUri,
    String name,
    List<int> payload, {
    String? expectedItemId,
  }) async {
    final metadata = _object(
      await _request('metadata', 'GET', metadataUri, token: token),
      'metadata',
      {200},
    );
    final itemId = _field(metadata, 'id', 'metadata');
    final etag = _field(metadata, 'eTag', 'metadata');
    if ((expectedItemId != null && itemId != expectedItemId) ||
        metadata['name'] != name ||
        metadata['size'] != payload.length) {
      throw const AppFolderFileProbeException('metadata');
    }
    final download = await _downloadAddress(token, metadata, itemId, etag);
    final result = await _request('download', 'GET', download);
    if (result.statusCode != 200) {
      throw AppFolderFileProbeException('download', result.statusCode);
    }
    if (result.bodyBytes.length != payload.length ||
        !List.generate(
          payload.length,
          (i) => payload[i] == result.bodyBytes[i],
        ).every((v) => v)) {
      throw const AppFolderFileProbeException('content');
    }
    final after = _object(
      await _request('confirm', 'GET', metadataUri, token: token),
      'confirm',
      {200},
    );
    if (after['id'] != itemId || after['eTag'] != etag) {
      throw const AppFolderFileProbeException('confirm');
    }
    return etag;
  }

  /// Real concurrency test only on a newly created synthetic race file.
  /// If the server accepts a stale commit, the test reports a blocker;
  /// no actual school-record file can be addressed by this method.
  static List<int> _racePayload(String nonce, String writer) => utf8.encode(
    jsonEncode({
      'format': 'skolary-synthetic-race-v1',
      'nonce': nonce,
      'writer': writer,
    }),
  );

  /// Read-only follow-up: checks the expected winning bytes and a stable
  /// current ETag. It cannot retroactively establish the earlier ETag.
  Future<String> verifyExistingRace(
    String token, {
    required String nonce,
  }) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
      throw const AppFolderFileProbeException('input');
    }
    final name = 'skolary-web-race-probe-$nonce.json';
    final folder = _object(
      await _request(
        'root',
        'GET',
        _graph('me/drive/special/approot'),
        token: token,
      ),
      'root',
      {200},
    );
    final root = _field(folder, 'id', 'root');
    final uri = _graph('me/drive/items/${Uri.encodeComponent(root)}:/$name', {
      r'$select': 'id,name,eTag,size,@microsoft.graph.downloadUrl',
    });
    await _verifyFile(token, uri, name, _racePayload(nonce, 'first'));
    return name;
  }

  Future<AppFolderRaceResult> runRace(
    String token, {
    required String nonce,
  }) async {
    final fixture = await _createFixture(token, nonce: nonce, race: true);
    Future<Uri> session(String phase, String etag) async {
      final result = await _request(
        phase,
        'POST',
        _graph(
          'me/drive/items/${Uri.encodeComponent(fixture.id)}/createUploadSession',
        ),
        token: token,
        headers: {'Content-Type': 'application/json', 'If-Match': etag},
        bytes: utf8.encode(
          jsonEncode({
            'item': {'@microsoft.graph.conflictBehavior': 'replace'},
          }),
        ),
      );
      final data = _object(result, phase, {200, 201});
      return _signed(data['uploadUrl'], phase);
    }

    Future<http.Response> commit(String phase, Uri target, List<int> bytes) =>
        _request(
          phase,
          'PUT',
          target,
          bytes: bytes,
          headers: {
            'Content-Range': 'bytes 0-${bytes.length - 1}/${bytes.length}',
          },
        );
    final first = await session('race-first-session', fixture.etag);
    final second = await session('race-second-session', fixture.etag);
    final a = _racePayload(nonce, 'first');
    final b = _racePayload(nonce, 'stale-second');
    final committed = _object(
      await commit('race-first-commit', first, a),
      'race-first-commit',
      {200, 201},
    );
    if (committed['id'] != fixture.id) {
      throw const AppFolderFileProbeException('race-first-id');
    }
    final fresh = await _verifyFile(
      token,
      fixture.metadataUri,
      fixture.name,
      a,
      expectedItemId: fixture.id,
    );
    if (fresh == fixture.etag) {
      throw const AppFolderFileProbeException('race-version-unchanged');
    }
    final stale = await commit('race-stale-commit', second, b);
    if (stale.statusCode == 200 || stale.statusCode == 201) {
      throw AppFolderFileProbeException(
        'race-stale-write-accepted',
        stale.statusCode,
      );
    }
    if (!const {404, 409, 412}.contains(stale.statusCode)) {
      throw AppFolderFileProbeException(
        'race-stale-commit-unproven',
        stale.statusCode,
      );
    }
    final finalTag = await _verifyFile(
      token,
      fixture.metadataUri,
      fixture.name,
      a,
      expectedItemId: fixture.id,
    );
    if (finalTag != fresh) {
      throw const AppFolderFileProbeException('race-final-version');
    }
    return AppFolderRaceResult(fixture.name, stale.statusCode);
  }
}

/// 404 means the upload session no longer exists, not a documented CAS
/// guarantee. The result is only returned after verifying the first commit
/// is byte-identical and has the exact same ETag as before the stale attempt.
class AppFolderRaceResult {
  const AppFolderRaceResult(this.name, this.staleStatus);
  final String name;
  final int staleStatus;
}

class AppFolderFileProbeException implements Exception {
  const AppFolderFileProbeException(this.phase, [this.status]);
  final String phase;
  final int? status;
  @override
  String toString() =>
      'AppFolder probe: $phase${status == null ? "" : " (HTTP $status)"}';
}
