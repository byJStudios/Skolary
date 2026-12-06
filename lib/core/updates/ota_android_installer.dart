// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ota_manifest.dart';
import 'ota_native_transport.dart';
import 'ota_panel_model.dart';

/// Native handoff returns OS status, not merely success of session.commit.
/// This interface never obtains installation permission automatically.
class OtaAndroidInstaller {
  const OtaAndroidInstaller({
    this.channel = const MethodChannel('jstudios/skolary/ota_install'),
  });

  final MethodChannel channel;

  Future<OtaInstallOutcome> install({
    required OtaStagedArtifact staged,
    required OtaManifest manifest,
    required OtaArchitecture architecture,
    required int installedBuild,
    required bool Function() stillSafe,
  }) async {
    if (!stillSafe() ||
        manifest.build <= installedBuild ||
        manifest.artifactFor(OtaPlatform.android, architecture) !=
            staged.artifact ||
        staged.watermark.fingerprint != manifest.fingerprint ||
        staged.watermark.build != manifest.build ||
        staged.watermark.channel != manifest.channel ||
        staged.watermark.sequence != manifest.sequence) {
      return OtaInstallOutcome.notReady;
    }
    try {
      final result = await channel.invokeMethod<String>('installAndroid', {
        'path': staged.file.absolute.path,
        'sha256': staged.artifact.sha256,
        'bytes': staged.artifact.bytes,
        'build': manifest.build,
        'version': manifest.version,
        'installedBuild': installedBuild,
      });
      return OtaInstallOutcome.values.firstWhere(
        (value) => value.name == result,
        orElse: () => OtaInstallOutcome.failed,
      );
    } on MissingPluginException {
      debugPrint('SKOLARY_OTA handoff_channel_missing');
      return OtaInstallOutcome.unavailable;
    } on PlatformException {
      debugPrint('SKOLARY_OTA handoff_platform_error');
      return OtaInstallOutcome.unavailable;
    } catch (_) {
      debugPrint('SKOLARY_OTA handoff_unexpected_error');
      return OtaInstallOutcome.unavailable;
    }
  }

  Future<bool> openSourceSettings() async {
    try {
      return await channel.invokeMethod<bool>('openSourceSettings') == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> cancel() async {
    try {
      return await channel.invokeMethod<bool>('cancelAndroid') == true;
    } catch (_) {
      return false;
    }
  }
}
