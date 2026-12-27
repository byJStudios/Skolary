// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

enum OtaChannel { pilot, stable, owner }

enum OtaPlatform { android, windows, web }

enum OtaArchitecture { arm64, x64, universal }

final _hex = RegExp(r'^[0-9a-f]{64}$');
final _keyId = RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$');
Never _bad(String message) => throw FormatException(message);

Map<String, dynamic> _object(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.length != keys.length ||
      !keys.every(value.containsKey)) {
    _bad('Invalid manifest object');
  }
  return value;
}

Object? _compactJson(String raw, int limit) {
  if (utf8.encode(raw).length > limit) _bad('Manifest too large');
  final parsed = jsonDecode(raw);
  if (jsonEncode(parsed) != raw) _bad('Noncompact or ambiguous JSON');
  return parsed;
}

int _number(Object? raw, int min, int max) {
  if (raw is! int || raw < min || raw > max) _bad('Invalid number');
  return raw;
}

String _string(Object? raw, RegExp pattern) {
  if (raw is! String || !pattern.hasMatch(raw)) _bad('Invalid string');
  return raw;
}

List<int> _b64(Object? raw, int max) {
  if (raw is! String ||
      raw.length > ((max + 2) ~/ 3) * 4 ||
      !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(raw)) {
    _bad('Invalid base64url');
  }
  final bytes = base64Url.decode(base64Url.normalize(raw));
  if (bytes.length > max ||
      base64Url.encode(bytes).replaceAll('=', '') != raw) {
    _bad('Noncanonical base64url');
  }
  return bytes;
}

T _enum<T extends Enum>(List<T> values, Object? raw) {
  for (final value in values) {
    if (value.name == raw) return value;
  }
  return _bad('Unknown enum value');
}

List<int> _version(Object? raw) {
  final text = _string(
    raw,
    RegExp(r'^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$'),
  );
  final parts = text.split('.').map(int.parse).toList();
  if (parts.any((part) => part > 65535)) _bad('Invalid version');
  return parts;
}

int _compareVersion(String a, String b) {
  final left = _version(a), right = _version(b);
  for (var i = 0; i < 3; i++) {
    final result = left[i].compareTo(right[i]);
    if (result != 0) return result;
  }
  return 0;
}

String _origin(String raw) {
  final uri = Uri.parse(raw);
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.hasPort ||
      uri.origin != raw) {
    _bad('Invalid pinned HTTPS origin');
  }
  return raw;
}

/// One trust configuration per release channel. No production key is embedded
/// by this library. Callers must supply the pinned, independently trusted keys.
class OtaTrust {
  OtaTrust({
    required this.channel,
    required String artifactOrigin,
    required String webOrigin,
    required Map<String, List<int>> keys,
    this.githubReleases = false,
  }) : artifactOrigin = _origin(artifactOrigin),
       webOrigin = _origin(webOrigin),
       keys = Map.unmodifiable(
         keys.map((id, bytes) {
           if (!_keyId.hasMatch(id) ||
               bytes.length != 32 ||
               bytes.any((b) => b < 0 || b > 255)) {
             _bad('Invalid trusted key');
           }
           return MapEntry(id, List<int>.unmodifiable(bytes));
         }),
       ) {
    if (channel == OtaChannel.owner && githubReleases) {
      _bad('Owner updates must not use public GitHub releases');
    }
    if (githubReleases && this.artifactOrigin != 'https://github.com') {
      _bad('Invalid GitHub release origin');
    }
  }
  final OtaChannel channel;
  final String artifactOrigin, webOrigin;
  final Map<String, List<int>> keys;
  final bool githubReleases;

  static const githubRepository = 'byJStudios/Skolary';

  Uri get catalogUri => Uri.parse(
    githubReleases
        ? 'https://raw.githubusercontent.com/$githubRepository/main/channels/${channel.name}/manifest.json'
        : '$artifactOrigin/channels/${channel.name}/manifest.json',
  );

  String artifactUrl(
    int build,
    OtaPlatform platform,
    OtaArchitecture arch,
    String sha256,
  ) {
    final ext = platform == OtaPlatform.android ? 'apk' : 'exe';
    final target = '${platform.name}/${arch.name}';
    return githubReleases
        ? '$artifactOrigin/$githubRepository/releases/download/${channel.name}-b$build/Skolary-${platform.name}-${arch.name}-$sha256.$ext'
        : '$artifactOrigin/releases/${channel.name}/$build/$target/$sha256.$ext';
  }

  /// A single GitHub-issued asset redirect, never a catalog redirect.
  /// The signed manifest still authenticates the exact downloaded bytes.
  Uri? githubAssetRedirect(String? location) {
    if (!githubReleases || location == null || location.length > 16384) {
      return null;
    }
    final uri = Uri.tryParse(location);
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment ||
        uri.path.isEmpty ||
        !const {
          'release-assets.githubusercontent.com',
          'objects.githubusercontent.com',
        }.contains(uri.host)) {
      return null;
    }
    return uri;
  }
}

class OtaArtifact {
  const OtaArtifact._(
    this.platform,
    this.architecture,
    this.url,
    this.sha256,
    this.bytes,
  );
  final OtaPlatform platform;
  final OtaArchitecture architecture;
  final String url, sha256;
  final int bytes;
}

extension OtaDisplayVersion on OtaManifest {
  String get displayVersion {
    // The historical Pilot migration carries a Stable package.
    final stableBridge =
        (version == '1.1.0' && build == 96) ||
        (version == '1.1.1' && build == 97);
    final label = channel == OtaChannel.pilot && !stableBridge
        ? 'Pilot'
        : 'Stable';
    return 'v$version $label';
  }
}

/// Constructible only through signature and schema verification.
class OtaManifest {
  OtaManifest._({
    required this.channel,
    required this.sequence,
    required this.version,
    required this.build,
    required this.minimumClientBuild,
    required this.sourceCommit,
    required this.publishedAt,
    required this.notes,
    required this.artifacts,
    required this.webEntry,
    required this.webStaticVersion,
    required this.fingerprint,
  });
  final OtaChannel channel;
  final int sequence, build, minimumClientBuild, publishedAt;
  final String version, sourceCommit, webEntry, webStaticVersion, fingerprint;
  final Map<String, String> notes;
  final List<OtaArtifact> artifacts;

  static Future<OtaManifest> verify(
    String raw,
    OtaTrust trust,
    DateTime now,
  ) async {
    final envelope = _object(_compactJson(raw, 128 * 1024), {
      'format',
      'keyId',
      'payload',
      'signature',
    });
    if (envelope['format'] != 'skolary-ota-envelope-v1') {
      _bad('Unknown envelope');
    }
    final keyId = _string(envelope['keyId'], _keyId);
    final publicKey = trust.keys[keyId];
    if (publicKey == null) _bad('Untrusted signing key');
    final payload = _b64(envelope['payload'], 64 * 1024);
    final signature = _b64(envelope['signature'], 64);
    if (signature.length != 64) _bad('Invalid signature length');
    final message = [
      ...utf8.encode('Skolary OTA manifest v1\n$keyId\n'),
      ...payload,
    ];
    final valid = await Ed25519().verify(
      message,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
    if (!valid) _bad('Invalid manifest signature');
    final data = _object(_compactJson(utf8.decode(payload), 64 * 1024), {
      'format',
      'channel',
      'sequence',
      'version',
      'build',
      'minimumClientBuild',
      'sourceCommit',
      'publishedAt',
      'notes',
      'artifacts',
      'web',
    });
    if (data['format'] != 'skolary-ota-manifest-v1' ||
        data['channel'] != trust.channel.name) {
      _bad('Wrong manifest or channel');
    }
    final seq = _number(data['sequence'], 1, 2147483647);
    _version(data['version']);
    final version = data['version'] as String;
    final build = _number(data['build'], 1, 2100000000);
    final minimum = _number(data['minimumClientBuild'], 1, build);
    final commit = _string(data['sourceCommit'], RegExp(r'^[0-9a-f]{40}$'));
    final timestamp = _number(data['publishedAt'], 1577836800, 4102444800);
    if (timestamp > now.millisecondsSinceEpoch ~/ 1000 + 300) {
      _bad('Future publication');
    }
    final rawNotes = data['notes'];
    if (rawNotes is! Map<String, dynamic> ||
        !rawNotes.containsKey('de') ||
        !rawNotes.containsKey('en') ||
        !rawNotes.keys.every(
          {'de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'}.contains,
        )) {
      _bad('Invalid release notes');
    }
    final notes = <String, String>{};
    for (final entry in rawNotes.entries) {
      final value = entry.value;
      if (value is! String ||
          value.trim().isEmpty ||
          utf8.encode(value).length > 4096 ||
          RegExp(r'[\x00-\x08\x0b-\x1f\x7f]').hasMatch(value)) {
        _bad('Invalid release note');
      }
      notes[entry.key] = value;
    }
    final rawArtifacts = data['artifacts'];
    if (rawArtifacts is! List ||
        rawArtifacts.length < (trust.channel == OtaChannel.owner ? 1 : 2) ||
        rawArtifacts.length > 5) {
      _bad('Invalid artifacts');
    }
    final artifacts = <OtaArtifact>[];
    final seen = <String>{};
    for (final rawArtifact in rawArtifacts) {
      final item = _object(rawArtifact, {
        'platform',
        'architecture',
        'url',
        'sha256',
        'bytes',
      });
      final platform = _enum(OtaPlatform.values, item['platform']);
      final arch = _enum(OtaArchitecture.values, item['architecture']);
      if (platform == OtaPlatform.web ||
          (platform == OtaPlatform.windows &&
              arch == OtaArchitecture.universal)) {
        _bad('Unsupported artifact target');
      }
      final target = '${platform.name}/${arch.name}';
      if (!seen.add(target)) _bad('Duplicate artifact target');
      final sha = _string(item['sha256'], _hex);
      final expected = trust.artifactUrl(build, platform, arch, sha);
      if (item['url'] != expected) {
        _bad('Untrusted or noncanonical artifact URL');
      }
      artifacts.add(
        OtaArtifact._(
          platform,
          arch,
          expected,
          sha,
          _number(item['bytes'], 1, 1024 * 1024 * 1024),
        ),
      );
    }
    if (trust.channel == OtaChannel.owner) {
      if (artifacts.length != 1 ||
          artifacts.single.platform != OtaPlatform.android ||
          artifacts.single.architecture != OtaArchitecture.arm64 ||
          artifacts.single.bytes > 128 * 1024 * 1024) {
        _bad('Owner channel is Android ARM64 only');
      }
    } else if (!artifacts.any((a) => a.platform == OtaPlatform.android) ||
        !artifacts.any((a) => a.platform == OtaPlatform.windows)) {
      _bad('Missing native platform');
    }
    final web = _object(data['web'], {'entry', 'staticVersion'});
    final entry = '${trust.webOrigin}/private-preview/';
    if (web['entry'] != entry) _bad('Untrusted web entry');
    return OtaManifest._(
      channel: trust.channel,
      sequence: seq,
      version: version,
      build: build,
      minimumClientBuild: minimum,
      sourceCommit: commit,
      publishedAt: timestamp,
      notes: Map.unmodifiable(notes),
      artifacts: List.unmodifiable(artifacts),
      webEntry: entry,
      webStaticVersion: _string(web['staticVersion'], _hex),
      fingerprint: crypto.sha256.convert(payload).toString(),
    );
  }

  OtaArtifact? artifactFor(OtaPlatform platform, OtaArchitecture arch) {
    for (final a in artifacts) {
      if (a.platform == platform && a.architecture == arch) return a;
    }
    if (platform == OtaPlatform.android) {
      for (final a in artifacts) {
        if (a.platform == platform &&
            a.architecture == OtaArchitecture.universal) {
          return a;
        }
      }
    }
    return null;
  }
}

class OtaWatermark {
  const OtaWatermark(this.channel, this.sequence, this.build, this.fingerprint);
  factory OtaWatermark.fromManifest(OtaManifest m) =>
      OtaWatermark(m.channel, m.sequence, m.build, m.fingerprint);
  final OtaChannel channel;
  final int sequence, build;
  final String fingerprint;
}

enum OtaStatus {
  available,
  current,
  manualUpgradeRequired,
  unavailable,
  rejected,
}

class OtaDecision {
  const OtaDecision._(
    this.status,
    this.watermark,
    this.artifact, [
    this.manifest,
  ]);
  final OtaStatus status;
  final OtaWatermark? watermark;
  final OtaArtifact? artifact;
  final OtaManifest? manifest;

  static OtaDecision assess(
    OtaManifest manifest, {
    required OtaChannel channel,
    required OtaPlatform platform,
    required OtaArchitecture architecture,
    required int installedBuild,
    required String installedVersion,
    OtaWatermark? previous,
  }) {
    _number(installedBuild, 1, 2100000000);
    _version(installedVersion);
    if (manifest.channel != channel ||
        (previous != null &&
            (previous.channel != channel ||
                manifest.sequence < previous.sequence ||
                manifest.build < previous.build ||
                ((manifest.sequence == previous.sequence ||
                        manifest.build == previous.build) &&
                    (manifest.fingerprint != previous.fingerprint ||
                        manifest.build != previous.build)))) ||
        (manifest.build > installedBuild &&
            _compareVersion(manifest.version, installedVersion) < 0)) {
      return const OtaDecision._(OtaStatus.rejected, null, null);
    }
    final next = OtaWatermark.fromManifest(manifest);
    if (manifest.build <= installedBuild) {
      return OtaDecision._(OtaStatus.current, next, null, manifest);
    }
    if (installedBuild < manifest.minimumClientBuild) {
      return OtaDecision._(
        OtaStatus.manualUpgradeRequired,
        next,
        null,
        manifest,
      );
    }
    final artifact = manifest.artifactFor(platform, architecture);
    return OtaDecision._(
      platform == OtaPlatform.web || artifact != null
          ? OtaStatus.available
          : OtaStatus.unavailable,
      next,
      artifact,
      manifest,
    );
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? result;
  @override
  void add(crypto.Digest data) {
    result = data;
  }

  @override
  void close() {}
}

/// Validates a stream without buffering an installer in memory. Does not
/// download, launch, install, or authorize an executable.
Future<void> verifyOtaArtifact(
  Stream<List<int>> stream,
  OtaArtifact artifact,
) async {
  final result = _DigestSink();
  final sink = crypto.sha256.startChunkedConversion(result);
  var count = 0;
  await for (final chunk in stream) {
    if (chunk.length > artifact.bytes - count ||
        chunk.any((b) => b < 0 || b > 255)) {
      _bad('Invalid artifact length or bytes');
    }
    count += chunk.length;
    sink.add(chunk);
  }
  sink.close();
  if (count != artifact.bytes || result.result.toString() != artifact.sha256) {
    _bad('Artifact integrity check failed');
  }
}
