import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/platform/native_errors.dart';
import 'revision_signed_url_policy.dart';

/// Presentation only. Never infer connectivity from free-form error messages.
bool isSyncConnectionFailure(Object error) =>
    error is TimeoutException ||
    error is http.ClientException ||
    isSocketFailure(error);

/// Graph transport is limited to this app's own OneDrive AppRoot.
/// No generic OneDrive browsing or broad Files.ReadWrite permission is needed.
class JStudiosV080GraphFile {
  const JStudiosV080GraphFile({
    required this.id,
    required this.etag,
    required this.content,
  });
  final String id;
  final String etag;
  final String content;
}

class JStudiosV080GraphException implements Exception {
  const JStudiosV080GraphException(this.message);
  final String message;
  @override
  String toString() => message;
}

class JStudiosV080GraphConflict extends JStudiosV080GraphException {
  const JStudiosV080GraphConflict()
    : super(
        'OneDrive wurde gleichzeitig geändert. Es wurde nichts überschrieben.',
      );
}

class JStudiosV080GraphUnauthorized extends JStudiosV080GraphException {
  const JStudiosV080GraphUnauthorized()
    : super('Microsoft-Sitzung abgelaufen. Bitte erneut synchronisieren.');
}

class JStudiosV080GraphAppRoot {
  JStudiosV080GraphAppRoot({
    http.Client? client,
    this.browserSignedUrlsOnly = false,
    this.readOnly = false,
    this.respectRevisionFence = false,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _targetFileName = fileName,
       _tenantProbe = false;

  /// An entirely separate namespace. Only the exact file observed through
  /// this transport may be written, never an externally supplied item ID.
  JStudiosV080GraphAppRoot.tenantProbe({
    required String nonce,
    http.Client? client,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       browserSignedUrlsOnly = true,
       readOnly = false,
       respectRevisionFence = false,
       _targetFileName = probeFileName(nonce),
       _tenantProbe = true;

  static String probeFileName(String nonce) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce)) {
      throw ArgumentError('Invalid synthetic sync nonce');
    }
    return 'skolary-web-sync-probe-$nonce.json';
  }

  final String _targetFileName;
  final bool _tenantProbe;
  bool _probeReadConfirmed = false;
  final http.Client _client;
  final bool browserSignedUrlsOnly;
  final bool readOnly;
  final bool respectRevisionFence;
  bool _revisionFenceObserved = false;
  final bool _ownsClient;
  String? _cacheToken;
  String? _root;
  JStudiosV080GraphFile? _cachedFile;

  void _selectToken(String token) {
    if (_cacheToken == token) return;
    _cacheToken = token;
    _probeReadConfirmed = false;
    _root = null;
    _cachedFile = null;
  }

  static const fileName = 'school-records-v080-v1.json';
  static const maxBytes = 8 * 1024 * 1024;

  Uri _uri(String path) => Uri.parse('https://graph.microsoft.com/v1.0/$path');

  // Both native and browser requests use bounded streaming with redirects
  // disabled. Only the explicit /content fallback may consume a 302 Location.
  Future<http.Response> _request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    if (readOnly && method != 'GET') {
      throw const JStudiosV080GraphException('Nur-Lesen-Modus.');
    }
    final isGraph = uri.host == 'graph.microsoft.com';
    if (isGraph) {
      if (uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment) {
        throw const JStudiosV080GraphException('Ungültiger Graph-Endpunkt.');
      }
    } else {
      _checkedSignedUrl(uri.toString());
      if (headers.keys.any((key) => key.toLowerCase() == 'authorization')) {
        throw const JStudiosV080GraphException(
          'Fremder Autorisierungsendpunkt.',
        );
      }
    }
    if (body != null && body.length > maxBytes) {
      throw const JStudiosV080GraphException('Cloud-Anfrage zu groß.');
    }
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers.addAll(headers);
    if (body != null) request.bodyBytes = body;
    final result = await _client
        .send(request)
        .timeout(
          Duration(seconds: browserSignedUrlsOnly || method != 'GET' ? 35 : 12),
        );
    final bytes = <int>[];
    final iterator = StreamIterator<List<int>>(result.stream);
    final deadline = Duration(
      seconds: browserSignedUrlsOnly || method == 'PUT' ? 90 : 15,
    );
    final clock = Stopwatch()..start();
    try {
      final length = result.contentLength;
      if (length != null && length > maxBytes) {
        throw const JStudiosV080GraphException('Cloud-Antwort zu groß.');
      }
      while (true) {
        final remaining = deadline - clock.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException('Cloud response deadline.');
        }
        if (!await iterator.moveNext().timeout(remaining)) break;
        final chunk = iterator.current;
        if (chunk.length > maxBytes - bytes.length) {
          throw const JStudiosV080GraphException('Cloud-Antwort zu groß.');
        }
        bytes.addAll(chunk);
      }
    } finally {
      await iterator.cancel();
    }
    return http.Response.bytes(
      bytes,
      result.statusCode,
      headers: result.headers,
    );
  }

  Future<http.Response> _get(Uri uri, String token, {String? etag}) async {
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      'If-None-Match': ?etag,
    };
    final response = await _request('GET', uri, headers: headers);
    if (response.statusCode == 401) {
      _cacheToken = null;
      _root = null;
      _cachedFile = null;
      throw const JStudiosV080GraphUnauthorized();
    }
    return response;
  }

  Map<String, dynamic> _object(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const JStudiosV080GraphException(
        'Microsoft Graph liefert ungültige Daten.',
      );
    }
    return decoded;
  }

  String _id(Map<String, dynamic> item) {
    final id = item['id'];
    if (id is! String || id.isEmpty) {
      throw const JStudiosV080GraphException(
        'Microsoft Graph hat keine Datei-ID geliefert.',
      );
    }
    return id;
  }

  Future<String> _appRootId(String token) async {
    final response = await _get(_uri('me/drive/special/approot'), token);
    if (response.statusCode != 200) {
      throw JStudiosV080GraphException(
        'OneDrive-Appordner nicht erreichbar (HTTP ${response.statusCode}). '
        'Schulkonto und AppFolder-Berechtigung prüfen.',
      );
    }
    return _id(_object(response.body));
  }

  /// Fresh metadata-only remote fence. A missing local journal is not
  /// evidence that this account has never migrated. Any existing marker
  /// (even malformed) disables the old protocol. No writes or content reads.
  Future<void> _requireLegacyOpen(String token, String rootId) async {
    if (!respectRevisionFence) return;
    if (_revisionFenceObserved) {
      throw const JStudiosV080GraphException(
        'Revision migration blocks legacy sync.',
      );
    }
    if (await _appRootId(token) != rootId) {
      throw const JStudiosV080GraphConflict();
    }
    for (final name in const [
      'skolary-migration-v1.json',
      'skolary-migration-freeze-v1.json',
    ]) {
      final response = await _request(
        'GET',
        _uri('me/drive/items/${Uri.encodeComponent(rootId)}:/$name'),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      );
      if (response.statusCode == 200) {
        _revisionFenceObserved = true;
        _cachedFile = null;
        throw const JStudiosV080GraphException(
          'Revision migration blocks legacy sync.',
        );
      }
      if (response.statusCode == 401) {
        throw const JStudiosV080GraphUnauthorized();
      }
      if (response.statusCode != 404) {
        throw const JStudiosV080GraphException(
          'Revision fence cannot be verified.',
        );
      }
    }
    if (await _appRootId(token) != rootId) {
      throw const JStudiosV080GraphConflict();
    }
  }

  Future<({String rootId, JStudiosV080GraphFile? file})> read(
    String token, {
    bool forceFresh = false,
    void Function(String)? onPhase,
  }) async {
    _selectToken(token);
    _probeReadConfirmed = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final result = await _readOnce(
          token,
          fresh: forceFresh || attempt != 0,
          onPhase: onPhase,
        );
        await _requireLegacyOpen(token, result.rootId);
        _probeReadConfirmed = true;
        return result;
      } on _JStudiosDownloadRetry {
        _cachedFile = null;
        if (attempt == 1) {
          throw const JStudiosV080GraphException(
            'OneDrive-Download unterbrochen (D02). Bitte Verbindung prüfen und erneut synchronisieren.',
          );
        }
        onPhase?.call('Download-Verbindung unterbrochen – neuer Versuch …');
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
    throw const JStudiosV080GraphException(
      'OneDrive-Download nicht abgeschlossen (D02).',
    );
  }

  Future<({String rootId, JStudiosV080GraphFile? file})> _readOnce(
    String token, {
    required bool fresh,
    void Function(String)? onPhase,
  }) async {
    final cachedRoot = _root;
    if (cachedRoot == null || fresh) {
      onPhase?.call('OneDrive-Appordner abrufen …');
      _root = await _appRootId(token);
      if (_root != cachedRoot) _cachedFile = null;
    }
    var rootId = _root!;
    await _requireLegacyOpen(token, rootId);
    onPhase?.call('Cloud-Dateiversion abrufen …');
    Uri metadataUri() =>
        _uri('me/drive/items/${Uri.encodeComponent(rootId)}:/$_targetFileName');
    var cached = fresh ? null : _cachedFile;
    var response = await _get(metadataUri(), token, etag: cached?.etag);
    if (response.statusCode == 404 && cachedRoot != null && !fresh) {
      // Distinguish a missing file from an invalidated cached folder ID.
      _root = await _appRootId(token);
      rootId = _root!;
      await _requireLegacyOpen(token, rootId);
      _cachedFile = null;
      cached = null;
      response = await _get(metadataUri(), token);
    }
    if (response.statusCode == 304 && cached != null) {
      return (rootId: rootId, file: cached);
    }
    if (response.statusCode == 404) {
      _cachedFile = null;
      return (rootId: rootId, file: null);
    }
    if (response.statusCode != 200) {
      throw JStudiosV080GraphException(
        'Cloud-Dateistatus nicht erreichbar (HTTP ${response.statusCode}).',
      );
    }
    final metadata = _object(response.body);
    if (_tenantProbe && metadata['name'] != _targetFileName) {
      throw const JStudiosV080GraphException(
        'Synthetische Datei-ID nicht bestaetigt.',
      );
    }
    final id = _id(metadata);
    final etag = metadata['eTag'];
    if (etag is! String || etag.isEmpty) {
      throw const JStudiosV080GraphException(
        'Cloud-ETag fehlt; kein sicherer Abgleich möglich.',
      );
    }
    final size = metadata['size'];
    if (size is num && size > maxBytes) {
      throw const JStudiosV080GraphException(
        'Cloud-Datei ist zu groß (8 MiB).',
      );
    }
    if (cached != null && cached.id == id && cached.etag == etag) {
      return (rootId: rootId, file: cached);
    }
    onPhase?.call('Cloud-Schuldaten herunterladen …');
    final fileResponse = await _download(metadata, id, token);
    if (fileResponse.statusCode != 200 ||
        fileResponse.bodyBytes.length > maxBytes) {
      throw JStudiosV080GraphException(
        'Cloud-Download fehlgeschlagen (HTTP ${fileResponse.statusCode}).',
      );
    }
    // Ensure the downloaded bytes are associated with this exact version.
    final confirmation = await _get(metadataUri(), token, etag: etag);
    if (confirmation.statusCode != 304) {
      if (confirmation.statusCode != 200 ||
          _object(confirmation.body)['eTag'] != etag ||
          _id(_object(confirmation.body)) != id) {
        _cachedFile = null;
        throw const JStudiosV080GraphConflict();
      }
    }
    final file = JStudiosV080GraphFile(
      id: id,
      etag: etag,
      content: utf8.decode(fileResponse.bodyBytes, allowMalformed: false),
    );
    _cachedFile = file;
    return (rootId: rootId, file: file);
  }

  Future<http.Response> _download(
    Map<String, dynamic> metadata,
    String id,
    String token,
  ) async {
    try {
      var raw = metadata['@microsoft.graph.downloadUrl'];
      if (browserSignedUrlsOnly && raw == null) {
        final itemUri = _uri('me/drive/items/${Uri.encodeComponent(id)}');
        for (final projected in [true, false]) {
          final response = await _get(
            projected
                ? itemUri.replace(
                    queryParameters: {
                      r'$select': 'id,@microsoft.graph.downloadUrl',
                    },
                  )
                : itemUri,
            token,
          );
          if (response.statusCode != 200) {
            throw JStudiosV080GraphException(
              'Download-Metadaten nicht erreichbar (HTTP ${response.statusCode}).',
            );
          }
          final details = _object(response.body);
          final tag = details['eTag'];
          if (_id(details) != id ||
              ((!projected || tag != null) && tag != metadata['eTag'])) {
            throw const JStudiosV080GraphConflict();
          }
          raw = details['@microsoft.graph.downloadUrl'];
          if (raw != null) break;
        }
      }
      Uri? signedUri = raw == null ? null : _checkedSignedUrl(raw);
      if (signedUri == null && browserSignedUrlsOnly) {
        throw const JStudiosV080GraphException(
          'Signierte OneDrive-Download-Adresse fehlt oder ist ungueltig (D03).',
        );
      }
      if (signedUri == null) {
        // Never let an authenticated Graph request follow a cross-host redirect.
        final response = await _request(
          'GET',
          _uri('me/drive/items/${Uri.encodeComponent(id)}/content'),
          headers: {'Authorization': 'Bearer $token'},
        );
        if (response.statusCode == 401) {
          throw const JStudiosV080GraphUnauthorized();
        }
        if (response.statusCode != 302) return response;
        signedUri = _checkedSignedUrl(response.headers['location']);
      }
      final response = await _request('GET', signedUri);
      if (const {
        401,
        403,
        404,
        408,
        500,
        502,
        503,
        504,
      }.contains(response.statusCode)) {
        throw const _JStudiosDownloadRetry();
      }
      return response;
    } on TimeoutException {
      throw const _JStudiosDownloadRetry();
    } catch (error) {
      if (error is http.ClientException || isSocketFailure(error)) {
        throw const _JStudiosDownloadRetry();
      }
      rethrow;
    }
  }

  /// Upload session supports If-Match and fail-on-conflict semantics.
  /// Never overwrite a competing device's upload with last-write-wins.
  Future<void> upload({
    required String token,
    required String rootId,
    required JStudiosV080GraphFile? previous,
    required String json,
    bool Function()? mayCommit,
    void Function()? onCommitAttempt,
  }) async {
    _selectToken(token);
    if (readOnly) {
      throw const JStudiosV080GraphException('Nur-Lesen-Modus.');
    }
    if (_tenantProbe &&
        (!_probeReadConfirmed ||
            rootId != _root ||
            !identical(previous, _cachedFile))) {
      throw const JStudiosV080GraphException(
        'Synthetisches Upload-Ziel nicht bestaetigt.',
      );
    }
    _probeReadConfirmed = false;
    // Never reuse cached bytes after a write attempt (even if response is lost).
    _cachedFile = null;
    final bytes = utf8.encode(json);
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const JStudiosV080GraphException(
        'Sync-Paket ist leer oder zu groß (8 MiB).',
      );
    }
    await _requireLegacyOpen(token, rootId);
    final isNew = previous == null;
    final target = isNew
        ? 'me/drive/items/${Uri.encodeComponent(rootId)}:/$_targetFileName:/createUploadSession'
        : 'me/drive/items/${Uri.encodeComponent(previous.id)}/createUploadSession';
    final headers = <String, String>{
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
    if (!isNew) {
      headers['If-Match'] = previous.etag;
    }
    final sessionBody = jsonEncode({
      'item': {'@microsoft.graph.conflictBehavior': isNew ? 'fail' : 'replace'},
    });
    if (!(mayCommit?.call() ?? true)) {
      throw StateError('Cloud write no longer admitted.');
    }
    final session = await _request(
      'POST',
      _uri(target),
      headers: headers,
      body: utf8.encode(sessionBody),
    );
    if (session.statusCode == 401) {
      throw const JStudiosV080GraphUnauthorized();
    }
    if (session.statusCode == 409 || session.statusCode == 412) {
      throw const JStudiosV080GraphConflict();
    }
    if (session.statusCode != 200 && session.statusCode != 201) {
      throw JStudiosV080GraphException(
        'Cloud-Upload wurde nicht vorbereitet (HTTP ${session.statusCode}). '
        'Möglicher Versionskonflikt – Daten nicht überschrieben.',
      );
    }
    final url = _object(session.body)['uploadUrl'];
    if (url is! String) {
      throw const JStudiosV080GraphException('Cloud-Upload-URL fehlt.');
    }
    final uploadUri = _checkedSignedUrl(url);
    // Upload sessions use short-lived preauthorized HTTPS URLs.
    // Do not send bearer tokens to this different host.
    final range = {
      'Content-Range': 'bytes 0-${bytes.length - 1}/${bytes.length}',
    };
    await _requireLegacyOpen(token, rootId);
    if (!(mayCommit?.call() ?? true)) {
      throw StateError('Cloud write no longer admitted.');
    }
    // Beyond this boundary a lost response may conceal a committed write.
    onCommitAttempt?.call();
    final committed = await _request(
      'PUT',
      uploadUri,
      headers: range,
      body: bytes,
    );
    if (committed.statusCode == 409 || committed.statusCode == 412) {
      throw const JStudiosV080GraphConflict();
    }
    await _requireLegacyOpen(token, rootId);
    if (committed.statusCode != 200 && committed.statusCode != 201) {
      throw JStudiosV080GraphException(
        'Cloud-Upload nicht bestätigt (HTTP ${committed.statusCode}). '
        'Kein lokaler Stand wurde als synchron markiert.',
      );
    }
  }

  Uri _checkedSignedUrl(Object? raw) {
    try {
      return RevisionSignedUrlPolicy.parse(raw);
    } on FormatException {
      throw const JStudiosV080GraphException(
        'Ungültige OneDrive-Dateiadresse.',
      );
    }
  }

  void dispose() {
    _cacheToken = null;
    _root = null;
    _cachedFile = null;
    if (_ownsClient) {
      _client.close();
    }
  }
}

class _JStudiosDownloadRetry implements Exception {
  const _JStudiosDownloadRetry();
}
