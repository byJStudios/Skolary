// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';

import 'package:flutter/services.dart';

import 'ota_manifest.dart';
import 'ota_native_transport.dart';

enum OtaInstallInspection {
  compatible,
  invalid,
  integrityFailed,
  packageMismatch,
  versionMismatch,
  signerMismatch,
  missingPublisher,
  busy,
  unavailable,
  notStaged,
}

/// Read-only native compatibility inspection. A positive result is not
/// permission to launch or install anything. Recheck at actual handoff.
class OtaPlatformInspector {
  const OtaPlatformInspector({
    this.channel = const MethodChannel('jstudios/skolary/ota_inspection'),
    this.windowsManifestTrust = const bool.fromEnvironment(
      'SKOLARY_OTA_WINDOWS_MANIFEST_TRUST',
    ),
    this.windowsPublisherSha256 = const String.fromEnvironment(
      'SKOLARY_OTA_WINDOWS_SIGNER_SHA256',
    ),
  });

  final MethodChannel channel;
  final String windowsPublisherSha256;
  final bool windowsManifestTrust;

  Future<OtaInstallInspection> inspect({
    required OtaStagedArtifact staged,
    required OtaManifest manifest,
    required OtaPlatform platform,
    required OtaArchitecture architecture,
    required int installedBuild,
  }) async {
    if (platform == OtaPlatform.web ||
        manifest.build <= installedBuild ||
        manifest.artifactFor(platform, architecture) != staged.artifact ||
        staged.watermark.fingerprint != manifest.fingerprint ||
        staged.watermark.build != manifest.build ||
        staged.watermark.channel != manifest.channel ||
        staged.watermark.sequence != manifest.sequence) {
      return OtaInstallInspection.invalid;
    }
    if (platform == OtaPlatform.windows &&
        !(windowsPublisherSha256.isEmpty
            ? windowsManifestTrust
            : RegExp(r'^[a-f0-9]{64}$').hasMatch(windowsPublisherSha256) &&
                  windowsPublisherSha256 != List.filled(64, '0').join())) {
      return OtaInstallInspection.missingPublisher;
    }
    try {
      final version = manifest.version.split('.').map(int.parse).toList();
      final response = await channel
          .invokeMethod<String>(
            platform == OtaPlatform.android
                ? 'inspectAndroid'
                : 'inspectWindows',
            {
              'path': staged.file.absolute.path,
              'sha256': staged.artifact.sha256,
              'bytes': staged.artifact.bytes,
              'build': manifest.build,
              'version': manifest.version,
              'installedBuild': installedBuild,
              if (platform == OtaPlatform.windows) ...{
                'major': version[0],
                'minor': version[1],
                'patch': version[2],
                'publisherSha256': windowsPublisherSha256,
              },
            },
          )
          .timeout(const Duration(minutes: 2));
      return OtaInstallInspection.values.firstWhere(
        (item) => item.name == response,
        orElse: () => OtaInstallInspection.unavailable,
      );
    } on PlatformException {
      return OtaInstallInspection.unavailable;
    } on MissingPluginException {
      return OtaInstallInspection.unavailable;
    } on TimeoutException {
      return OtaInstallInspection.unavailable;
    } catch (_) {
      return OtaInstallInspection.invalid;
    }
  }
}
