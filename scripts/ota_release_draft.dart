import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:schul_manager_2/core/updates/ota_manifest.dart';

/// Offline release preparation only. No private key, network, upload or execution.
class ReleaseInput {
  const ReleaseInput(this.platform, this.architecture, this.file);
  final OtaPlatform platform;
  final OtaArchitecture architecture;
  final File file;
}

// Authoring-only check: clients must still verify previously signed catalogs.
// Detect the observed UTF-8-as-Windows-1252/Latin-1 sequences rather than
// silently rewriting a signed message. Real non-ASCII text is supported.
bool _hasBrokenEncoding(String text) =>
    RegExp(r'[\u0080-\u009f\ufffd]').hasMatch(text) ||
    RegExp(
      r'[\u00c2\u00c3][\u00a0-\u00bf\u0152\u0153\u0160\u0161\u0178\u017d\u017e\u0192\u02c6\u02dc\u2013-\u201e\u2020-\u2022\u2026\u2030\u2039\u203a\u20ac\u2122]',
    ).hasMatch(text) ||
    RegExp(r'\u00e2[\u0080-\u00bf\u2013-\u201e\u2020-\u2022\u2026\u20ac]{2}')
        .hasMatch(text);

class ReleaseDraft {
  ReleaseDraft._(this.payload, this.keyId, this.trust, this.files);
  final String payload, keyId;
  final OtaTrust trust;
  final Map<String, File> files;

  List<int> get signingMessage =>
      utf8.encode('Skolary OTA manifest v1\n$keyId\n$payload');

  static String _b64(List<int> data) =>
      base64Url.encode(data).replaceAll('=', '');

  File _assetFile(Directory folder, String name) =>
      File('${folder.path}${Platform.pathSeparator}$name');

  /// New local directory only; the publisher must not treat staging as approval.
  Future<void> stageAssets(Directory folder) async {
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FormatException('New asset directory required');
    }
    await folder.create();
    for (final entry in files.entries) {
      final destination = _assetFile(folder, entry.key);
      await destination.create(exclusive: true);
      await entry.value.copy(destination.path);
    }
  }

  /// Verify the actual upload inventory, not merely the original build paths.
  Future<void> verifyStagedAssets(
    Directory folder,
    OtaManifest manifest,
  ) async {
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('Staging directory missing');
    }
    final entries = await folder.list(followLinks: false).toList();
    if (entries.length != files.length ||
        entries.length != manifest.artifacts.length) {
      throw const FormatException('Unexpected staging inventory');
    }
    for (final artifact in manifest.artifacts) {
      final name = Uri.parse(artifact.url).pathSegments.last;
      if (!files.containsKey(name)) {
        throw const FormatException('Unexpected staged artifact');
      }
      final file = _assetFile(folder, name);
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FormatException('Staged artifact missing');
      }
      await verifyOtaArtifact(file.openRead(), artifact);
    }
  }

  /// Produce human-readable manual downloads from an independently verified
  /// signed public release. The canonical OTA inventory and URL contract stay
  /// unchanged, including for previously installed clients.
  Future<void> stageManualAssets({
    required Directory otaFolder,
    required Directory manualFolder,
    required String envelope,
    required DateTime now,
  }) async {
    if (!trust.githubReleases || trust.channel == OtaChannel.owner) {
      throw const FormatException('Public manual downloads only');
    }
    final manifest = await OtaManifest.verify(envelope, trust, now);
    if (manifest.fingerprint !=
        crypto.sha256.convert(utf8.encode(payload)).toString()) {
      throw const FormatException('Signed release differs from draft');
    }
    await verifyStagedAssets(otaFolder, manifest);
    if (await FileSystemEntity.type(manualFolder.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FormatException('New manual download directory required');
    }
    await manualFolder.create();
    final checksums = <String>[];
    for (final artifact in manifest.artifacts) {
      final original = _assetFile(
        otaFolder,
        Uri.parse(artifact.url).pathSegments.last,
      );
      final prefix = 'Skolary-v${manifest.version}-b${manifest.build}';
      final suffix = artifact.platform == OtaPlatform.android
          ? 'Android-${artifact.architecture.name}.apk'
          : 'Windows-${artifact.architecture.name}-Setup.exe';
      final name = '$prefix-$suffix';
      final destination = _assetFile(manualFolder, name);
      await destination.create(exclusive: true);
      await original.copy(destination.path);
      await verifyOtaArtifact(destination.openRead(), artifact);
      checksums.add('${artifact.sha256}  $name');
    }
    // A changed source inventory invalidates the run even if a copy happened
    // to match. Never treat a partial output without the manifest as ready.
    await verifyStagedAssets(otaFolder, manifest);
    final checksumFile = _assetFile(manualFolder, 'SHA256SUMS.txt');
    await checksumFile.create(exclusive: true);
    await checksumFile.writeAsString('${checksums.join('\n')}\n', flush: true);
  }

  /// Signature must be supplied by a separate offline signer. The actual
  /// application verifier independently checks the complete envelope.
  Future<String> finalize(
    List<int> signature, {
    required DateTime now,
    String? previousEnvelope,
  }) async {
    final raw = jsonEncode({
      'format': 'skolary-ota-envelope-v1',
      'keyId': keyId,
      'payload': _b64(utf8.encode(payload)),
      'signature': _b64(signature),
    });
    final manifest = await OtaManifest.verify(raw, trust, now);
    if (previousEnvelope != null) {
      final previous = await OtaManifest.verify(previousEnvelope, trust, now);
      final decision = OtaDecision.assess(
        manifest,
        channel: trust.channel,
        platform: trust.channel == OtaChannel.owner
            ? OtaPlatform.android
            : OtaPlatform.windows,
        architecture: trust.channel == OtaChannel.owner
            ? OtaArchitecture.arm64
            : OtaArchitecture.x64,
        installedBuild: previous.build,
        installedVersion: previous.version,
        previous: OtaWatermark.fromManifest(previous),
      );
      if (manifest.build <= previous.build ||
          manifest.sequence <= previous.sequence ||
          decision.status == OtaStatus.rejected) {
        throw const FormatException('Release must advance build and sequence');
      }
    }
    for (final artifact in manifest.artifacts) {
      final name = Uri.parse(artifact.url).pathSegments.last;
      final file = files[name];
      if (file == null ||
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw const FormatException('Release artifact missing');
      }
      await verifyOtaArtifact(file.openRead(), artifact);
    }
    return raw;
  }

  static Future<ReleaseDraft> prepare({
    required OtaTrust trust,
    required String keyId,
    required String version,
    required int build,
    required int sequence,
    required int minimumClientBuild,
    required String sourceCommit,
    required DateTime publishedAt,
    required Map<String, String> notes,
    required String webStaticVersion,
    required List<ReleaseInput> inputs,
  }) async {
    final owner = trust.channel == OtaChannel.owner;
    if ((!trust.githubReleases && !owner) ||
        trust.keys[keyId] == null ||
        trust.keys[keyId]!.every((b) => b == 0) ||
        build < 1 ||
        build > 2100000000 ||
        sequence < 1 ||
        sequence > 2147483647 ||
        minimumClientBuild < 1 ||
        minimumClientBuild > build ||
        !RegExp(
          r'^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$',
        ).hasMatch(version) ||
        version.split('.').any((p) => int.parse(p) > 65535) ||
        !RegExp(r'^[a-f0-9]{40}$').hasMatch(sourceCommit) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(webStaticVersion) ||
        inputs.length < (owner ? 1 : 2) ||
        inputs.length > 5 ||
        !notes.containsKey('de') ||
        !notes.containsKey('en') ||
        notes.entries.any(
          (e) =>
              !const {
                'de',
                'en',
                'lb',
                'ru',
                'pl',
                'tr',
                'uk',
              }.contains(e.key) ||
              e.value.trim().isEmpty ||
              _hasBrokenEncoding(e.value) ||
              utf8.encode(e.value).length > 4096 ||
              RegExp(r'[\x00-\x08\x0b-\x1f\x7f]').hasMatch(e.value),
        )) {
      throw const FormatException('Invalid release preparation metadata');
    }
    final timestamp = publishedAt.millisecondsSinceEpoch ~/ 1000;
    if (timestamp < 1577836800 || timestamp > 4102444800) {
      throw const FormatException('Invalid publication date');
    }
    final targets = <String>{};
    final paths = <String>{};
    final files = <String, File>{};
    final artifacts = <Map<String, Object>>[];
    final sorted = [...inputs]
      ..sort(
        (a, b) => '${a.platform.name}/${a.architecture.name}'.compareTo(
          '${b.platform.name}/${b.architecture.name}',
        ),
      );
    for (final input in sorted) {
      final target = '${input.platform.name}/${input.architecture.name}';
      final extension = input.platform == OtaPlatform.android ? '.apk' : '.exe';
      if (input.platform == OtaPlatform.web ||
          (input.platform == OtaPlatform.windows &&
              input.architecture == OtaArchitecture.universal) ||
          !targets.add(target) ||
          !input.file.path.toLowerCase().endsWith(extension) ||
          await FileSystemEntity.type(input.file.path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw const FormatException('Invalid release artifact target');
      }
      final canonical = await input.file.resolveSymbolicLinks();
      if (!paths.add(
        Platform.isWindows ? canonical.toLowerCase() : canonical,
      )) {
        throw const FormatException('Duplicate release file');
      }
      final file = File(canonical);
      final before = await file.stat();
      if (before.size < 1 || before.size > 1024 * 1024 * 1024) {
        throw const FormatException('Invalid release artifact size');
      }
      var count = 0;
      final digest = await crypto.sha256
          .bind(
            file.openRead().map((chunk) {
              count += chunk.length;
              if (count > before.size) {
                throw const FormatException('Artifact changed');
              }
              return chunk;
            }),
          )
          .single;
      final after = await file.stat();
      if (count != before.size ||
          before.size != after.size ||
          before.modified != after.modified) {
        throw const FormatException('Artifact changed during preparation');
      }
      final sha = digest.toString();
      final url = trust.artifactUrl(
        build,
        input.platform,
        input.architecture,
        sha,
      );
      files[Uri.parse(url).pathSegments.last] = file;
      artifacts.add({
        'platform': input.platform.name,
        'architecture': input.architecture.name,
        'url': url,
        'sha256': sha,
        'bytes': count,
      });
    }
    if (owner) {
      if (inputs.length != 1 ||
          inputs.single.platform != OtaPlatform.android ||
          inputs.single.architecture != OtaArchitecture.arm64) {
        throw const FormatException('Owner channel is Android ARM64 only');
      }
    } else if (!inputs.any((i) => i.platform == OtaPlatform.android) ||
        !inputs.any((i) => i.platform == OtaPlatform.windows)) {
      throw const FormatException('Both native platforms required');
    }
    final sortedNotes = <String, String>{
      for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'])
        if (notes.containsKey(language)) language: notes[language]!,
    };
    final payload = jsonEncode({
      'format': 'skolary-ota-manifest-v1',
      'channel': trust.channel.name,
      'sequence': sequence,
      'version': version,
      'build': build,
      'minimumClientBuild': minimumClientBuild,
      'sourceCommit': sourceCommit,
      'publishedAt': timestamp,
      'notes': sortedNotes,
      'artifacts': artifacts,
      'web': {
        'entry': '${trust.webOrigin}/private-preview/',
        'staticVersion': webStaticVersion,
      },
    });
    return ReleaseDraft._(payload, keyId, trust, Map.unmodifiable(files));
  }
}
