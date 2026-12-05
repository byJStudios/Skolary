// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as path;

import 'ota_gate.dart';
import 'ota_manifest.dart';

enum OtaTransferFailure {
  httpStatus,
  invalidResponse,
  timeout,
  cancelled,
  stale,
}

class OtaTransferException implements Exception {
  const OtaTransferException(this.failure);
  final OtaTransferFailure failure;
  @override
  String toString() => 'OTA transfer: $failure';
}

typedef OtaClientFactory = http.Client Function();
http.Client _nativeClient() => IOClient(HttpClient()..autoUncompress = false);

/// Verified staging only. No installation or execution; callers must recheck
/// the current release, file integrity and platform signer before installation.
class OtaStagedArtifact {
  OtaStagedArtifact._(
    this.file,
    this.artifact,
    this.watermark,
    this._directory,
  );
  final File file;
  final OtaArtifact artifact;
  final OtaWatermark watermark;
  final Directory _directory;
  Future<void> discard() async {
    if (await file.exists()) await file.delete();
    if (await _directory.exists()) await _directory.delete();
  }
}

class OtaNativeTransport {
  OtaNativeTransport(
    this.gate, {
    OtaClientFactory? clientFactory,
    this.ownerTokenProvider,
    this.dailyCatalogStore,
    this.idleTimeout = const Duration(seconds: 20),
    this.catalogTimeout = const Duration(seconds: 45),
    this.downloadTimeout = const Duration(minutes: 15),
  }) : _clientFactory = clientFactory ?? _nativeClient {
    if (idleTimeout <= Duration.zero ||
        catalogTimeout <= Duration.zero ||
        downloadTimeout <= Duration.zero) {
      throw ArgumentError('Positive timeouts required');
    }
    if ((gate.trust.channel == OtaChannel.owner) !=
        (ownerTokenProvider != null)) {
      throw ArgumentError(
        'Owner credentials must be isolated to the owner channel',
      );
    }
  }
  final OtaGate gate;
  final OtaClientFactory _clientFactory;
  final Future<String> Function()? ownerTokenProvider;
  final OtaDailyCatalogStore? dailyCatalogStore;
  final Duration idleTimeout, catalogTimeout, downloadTimeout;
  Uri get catalogUri => gate.trust.catalogUri;
  void _active(Stopwatch watch, Duration limit, bool Function()? cancelled) {
    if (cancelled?.call() == true) {
      throw const OtaTransferException(OtaTransferFailure.cancelled);
    }
    if (watch.elapsed >= limit) {
      throw const OtaTransferException(OtaTransferFailure.timeout);
    }
  }

  Future<http.StreamedResponse> _request(
    http.Client client,
    Uri uri,
    Stopwatch watch,
    Duration limit, {
    required int maximum,
    int? exact,
    required bool catalog,
    bool Function()? cancelled,
  }) async {
    _active(watch, limit, cancelled);
    final trust = gate.trust;
    if ((catalog
            ? uri != trust.catalogUri
            : uri.origin != trust.artifactOrigin) ||
        uri.scheme != 'https' ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Unexpected OTA URL');
    }
    Future<http.StreamedResponse> send(Uri target) async {
      _active(watch, limit, cancelled);
      final request = http.Request('GET', target)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers.addAll({
          'accept': catalog
              ? (trust.githubReleases
                    ? 'text/plain, application/json'
                    : 'application/json')
              : 'application/octet-stream',
          'accept-encoding': 'identity',
          if (catalog) 'cache-control': 'no-cache',
        });
      final ownerToken = ownerTokenProvider;
      if (ownerToken != null) {
        if (target.origin != trust.artifactOrigin ||
            trust.githubReleases ||
            (catalog
                ? target != trust.catalogUri
                : !RegExp(
                    r'^/releases/owner/[1-9][0-9]{0,9}/android/arm64/[0-9a-f]{64}\.apk$',
                  ).hasMatch(target.path))) {
          throw const FormatException('Unexpected owner OTA request');
        }
        final token = await ownerToken().timeout(limit - watch.elapsed);
        _active(watch, limit, cancelled);
        if (token.length > 16384 ||
            !RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$')
                .hasMatch(token)) {
          throw const FormatException('Invalid owner authorization');
        }
        request.headers['authorization'] = 'Bearer $token';
        request.headers['cache-control'] = 'no-store';
      }
      final remaining = limit - watch.elapsed;
      return client
          .send(request)
          .timeout(
            remaining < idleTimeout ? remaining : idleTimeout,
            onTimeout: () =>
                throw const OtaTransferException(OtaTransferFailure.timeout),
          );
    }

    var response = await send(uri);
    _active(watch, limit, cancelled);
    if (!catalog &&
        trust.githubReleases &&
        const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
      final next = trust.githubAssetRedirect(response.headers['location']);
      if (next == null) {
        throw const OtaTransferException(OtaTransferFailure.invalidResponse);
      }
      await response.stream.listen((_) {}).cancel().timeout(idleTimeout);
      response = await send(next);
      _active(watch, limit, cancelled);
    }

    if (response.statusCode != 200) {
      throw const OtaTransferException(OtaTransferFailure.httpStatus);
    }
    final encoding = response.headers['content-encoding'];
    final length = response.contentLength;
    final media = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if ((encoding != null && encoding.trim().toLowerCase() != 'identity') ||
        response.headers.containsKey('content-range') ||
        (length != null &&
            (length < 0 ||
                length > maximum ||
                (exact != null && length != exact))) ||
        (catalog &&
            media != 'application/json' &&
            !(trust.githubReleases && media == 'text/plain'))) {
      throw const OtaTransferException(OtaTransferFailure.invalidResponse);
    }
    return response;
  }

  Stream<List<int>> _bounded(
    http.StreamedResponse response,
    Stopwatch watch,
    Duration limit,
    int maximum,
    bool Function()? cancelled,
  ) async* {
    var received = 0;
    try {
      await for (final chunk in response.stream.timeout(idleTimeout)) {
        _active(watch, limit, cancelled);
        if (chunk.length > maximum - received ||
            chunk.any((b) => b < 0 || b > 255)) {
          throw const OtaTransferException(OtaTransferFailure.invalidResponse);
        }
        received += chunk.length;
        yield chunk;
      }
    } on TimeoutException {
      throw const OtaTransferException(OtaTransferFailure.timeout);
    }
    _active(watch, limit, cancelled);
    if (response.contentLength != null && received != response.contentLength) {
      throw const OtaTransferException(OtaTransferFailure.invalidResponse);
    }
  }

  Future<OtaDecision> check({
    required DateTime now,
    required OtaPlatform platform,
    required OtaArchitecture architecture,
    required int installedBuild,
    required String installedVersion,
    bool Function()? cancelled,
  }) async {
    const maximum = 128 * 1024;
    final watch = Stopwatch()..start();
    final client = _clientFactory();
    try {
      final response = await _request(
        client,
        catalogUri,
        watch,
        catalogTimeout,
        maximum: maximum,
        catalog: true,
        cancelled: cancelled,
      );
      final bytes = <int>[];
      await for (final chunk in _bounded(
        response,
        watch,
        catalogTimeout,
        maximum,
        cancelled,
      )) {
        bytes.addAll(chunk);
      }
      final raw = utf8.decode(bytes);
      _active(watch, catalogTimeout, cancelled);
      final decision = await gate.evaluate(
        raw,
        now: now,
        platform: platform,
        architecture: architecture,
        installedBuild: installedBuild,
        installedVersion: installedVersion,
      );
      _active(watch, catalogTimeout, cancelled);
      final mark = decision.watermark;
      if (mark != null) {
        try {
          await dailyCatalogStore?.rememberDailyCatalog(
            mark,
            otaLocalDay(now),
            raw,
          );
        } catch (_) {
          // A cache failure must not invalidate an otherwise verified offer.
        }
      }
      return decision;
    } finally {
      client.close();
    }
  }

  /// Re-verify the complete signed envelope from the same local calendar day.
  /// This performs no network request and cannot bypass the high-water mark.
  Future<OtaDecision?> restoreDaily({
    required DateTime now,
    required OtaPlatform platform,
    required OtaArchitecture architecture,
    required int installedBuild,
    required String installedVersion,
  }) async {
    try {
      final raw = await dailyCatalogStore?.readDailyCatalog(
        gate.trust.channel,
        otaLocalDay(now),
      );
      if (raw == null) return null;
      final decision = await gate.evaluate(
        raw,
        now: now,
        platform: platform,
        architecture: architecture,
        installedBuild: installedBuild,
        installedVersion: installedVersion,
      );
      return decision.watermark == null ? null : decision;
    } catch (_) {
      // Invalid, corrupt or obsolete cache: require a real network check.
      return null;
    }
  }

  Future<void> requireCurrent(OtaWatermark mark) async {
    if (mark.channel != gate.trust.channel ||
        await gate.store.read(gate.trust.channel) != encodeOtaWatermark(mark)) {
      throw const OtaTransferException(OtaTransferFailure.stale);
    }
  }

  /// Supply an existing app-private staging directory. A unique subdirectory
  /// prevents accidental reuse of a partial file from an earlier transfer.
  Future<OtaStagedArtifact> stage(
    OtaDecision decision,
    Directory privateStagingRoot, {
    bool Function()? cancelled,
    void Function(int received, int total)? progress,
  }) async {
    final artifact = decision.artifact, mark = decision.watermark;
    if (decision.status != OtaStatus.available ||
        artifact == null ||
        mark == null) {
      throw ArgumentError('Verified native update offer required');
    }
    final expected = gate.trust.artifactUrl(
      mark.build,
      artifact.platform,
      artifact.architecture,
      artifact.sha256,
    );
    if (artifact.url != expected) {
      throw const FormatException('Unexpected artifact URL');
    }
    final watch = Stopwatch()..start();
    _active(watch, downloadTimeout, cancelled);
    await requireCurrent(mark);
    if (await FileSystemEntity.type(
          privateStagingRoot.path,
          followLinks: false,
        ) !=
        FileSystemEntityType.directory) {
      throw ArgumentError('Existing app-private staging directory required');
    }
    final directory = await privateStagingRoot.createTemp('skolary-ota-');
    final part = File(path.join(directory.path, 'payload.part'));
    final complete = File(path.join(directory.path, 'verified.bin'));
    http.Client? client;
    RandomAccessFile? writer;
    var ready = false;
    try {
      client = _clientFactory();
      final response = await _request(
        client,
        Uri.parse(artifact.url),
        watch,
        downloadTimeout,
        maximum: artifact.bytes,
        exact: artifact.bytes,
        catalog: false,
        cancelled: cancelled,
      );
      final output = await part.open(mode: FileMode.writeOnly);
      writer = output;
      var received = 0;
      Stream<List<int>> copy() async* {
        await for (final chunk in _bounded(
          response,
          watch,
          downloadTimeout,
          artifact.bytes,
          cancelled,
        )) {
          await output.writeFrom(chunk);
          received += chunk.length;
          progress?.call(received, artifact.bytes);
          yield chunk;
        }
      }

      await verifyOtaArtifact(copy(), artifact);
      await output.flush();
      await output.close();
      writer = null;
      await verifyOtaArtifact(part.openRead(), artifact);
      _active(watch, downloadTimeout, cancelled);
      await requireCurrent(mark);
      final staged = await part.rename(complete.path);
      ready = true;
      return OtaStagedArtifact._(staged, artifact, mark, directory);
    } finally {
      client?.close();
      try {
        await writer?.close();
      } finally {
        if (!ready) {
          if (await part.exists()) await part.delete();
          if (await complete.exists()) await complete.delete();
          if (await directory.exists()) await directory.delete();
        }
      }
    }
  }
}
