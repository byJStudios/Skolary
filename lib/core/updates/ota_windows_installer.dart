// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:flutter/services.dart';

import 'ota_manifest.dart';
import 'ota_native_transport.dart';
import 'ota_panel_model.dart';

/// Two-phase Windows handoff: keep a checked executable locked in native
/// code, then recheck the signed offer and workspace before opening setup.
class OtaWindowsInstaller {
  const OtaWindowsInstaller({
    this.channel = const MethodChannel('jstudios/skolary/ota_inspection'),
    this.manifestTrust = const bool.fromEnvironment(
      'SKOLARY_OTA_WINDOWS_MANIFEST_TRUST',
    ),
    this.publisherSha256 = const String.fromEnvironment(
      'SKOLARY_OTA_WINDOWS_SIGNER_SHA256',
    ),
  });

  final MethodChannel channel;
  final String publisherSha256;
  final bool manifestTrust;

  bool get available => publisherSha256.isEmpty
      ? manifestTrust
      : RegExp(r'^[a-f0-9]{64}$').hasMatch(publisherSha256) &&
            publisherSha256 != List.filled(64, '0').join();

  Future<OtaInstallOutcome> install({
    required OtaStagedArtifact staged,
    required OtaManifest manifest,
    required OtaArchitecture architecture,
    required int installedBuild,
    required bool Function() stillSafe,
    required Future<void> Function() verifyCurrent,
  }) async {
    if (!available ||
        !stillSafe() ||
        manifest.build <= installedBuild ||
        manifest.artifactFor(OtaPlatform.windows, architecture) !=
            staged.artifact ||
        staged.watermark.fingerprint != manifest.fingerprint ||
        staged.watermark.build != manifest.build ||
        staged.watermark.channel != manifest.channel ||
        staged.watermark.sequence != manifest.sequence) {
      return OtaInstallOutcome.notReady;
    }
    var launched = false;
    try {
      final version = manifest.version.split('.').map(int.parse).toList();
      final response = await channel.invokeMethod<String>(
        'prepareWindowsInstall',
        {
          'path': staged.file.absolute.path,
          'sha256': staged.artifact.sha256,
          'bytes': staged.artifact.bytes,
          'build': manifest.build,
          'installedBuild': installedBuild,
          'version': manifest.version,
          'major': version[0],
          'minor': version[1],
          'patch': version[2],
          'publisherSha256': publisherSha256,
        },
      );
      if (response == 'cancelled') return OtaInstallOutcome.cancelled;
      if (response == null ||
          !RegExp(r'^prepared:[1-9][0-9]{0,19}$').hasMatch(response)) {
        return OtaInstallOutcome.failed;
      }
      if (!stillSafe()) return OtaInstallOutcome.cancelled;
      await verifyCurrent();
      if (!stillSafe()) return OtaInstallOutcome.cancelled;
      final outcome = await channel.invokeMethod<String>(
        'launchWindowsInstall',
        response.substring('prepared:'.length),
      );
      launched = outcome == 'launched';
      if (launched) return OtaInstallOutcome.launched;
      if (outcome == 'cancelled') return OtaInstallOutcome.cancelled;
      return OtaInstallOutcome.failed;
    } catch (_) {
      return OtaInstallOutcome.unavailable;
    } finally {
      if (!launched) await cancel();
    }
  }

  Future<bool> cancel() async {
    try {
      return await channel.invokeMethod<bool>('cancelWindowsInstall') == true;
    } catch (_) {
      return false;
    }
  }
}
