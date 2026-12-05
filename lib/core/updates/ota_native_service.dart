// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../app_version.dart';
import '../access_control.dart';
import 'ota_gate.dart';
import 'ota_android_installer.dart';
import 'ota_windows_installer.dart';
import 'ota_manifest.dart';
import 'ota_native_controller.dart';
import 'ota_native_transport.dart';
import 'ota_platform_inspection.dart';
import 'ota_sqlite_watermark_store.dart';

/// Native OTA is opt-in. The initial pilot/stable catalog contains ordinary
/// tester artifacts only, never privileged owner builds. Keep owner builds
/// outside this channel until a separate owner distribution is defined.
class OtaNativeConfiguration {
  const OtaNativeConfiguration({
    required this.trust,
    required this.platform,
    required this.architecture,
  });
  final OtaTrust trust;
  final OtaPlatform platform;
  final OtaArchitecture architecture;

  static const explicitlyEnabled = bool.fromEnvironment('SKOLARY_OTA_ENABLED');
  static const testerBuild = bool.fromEnvironment('SKOLARY_TESTER_BUILD');

  static OtaNativeConfiguration? fromBuild() {
    if (!explicitlyEnabled || JStudiosAppVersion.nativePilotInspection) {
      return null;
    }
    const channel = String.fromEnvironment('SKOLARY_OTA_CHANNEL');
    const origin = String.fromEnvironment('SKOLARY_OTA_ARTIFACT_ORIGIN');
    const webOrigin = String.fromEnvironment('SKOLARY_OTA_WEB_ORIGIN');
    const github = bool.fromEnvironment('SKOLARY_OTA_GITHUB_RELEASES');
    const keyId = String.fromEnvironment('SKOLARY_OTA_KEY_ID');
    const publicKey = String.fromEnvironment('SKOLARY_OTA_PUBLIC_KEY');
    const owner = bool.fromEnvironment('SKOLARY_OWNER_OTA_ENABLED');
    if (owner) {
      final authority = Uri.tryParse(AccessControl.centralAuthorityEndpoint);
      if (testerBuild ||
          channel != 'owner' ||
          github ||
          !AccessControl.hasConfiguredAdminId ||
          !AccessControl.directoryAdmissionEnabled ||
          authority == null ||
          authority.scheme != 'https' ||
          authority.origin != origin ||
          authority.path != '/v1/admin/execute') {
        return null;
      }
    } else if (!testerBuild || channel == 'owner') {
      return null;
    }
    return parse(
      channel: channel,
      origin: origin,
      webOrigin: webOrigin,
      keyId: keyId,
      publicKey: publicKey,
      abi: Abi.current(),
      githubReleases: github,
    );
  }

  static OtaNativeConfiguration? parse({
    required String channel,
    required String origin,
    required String webOrigin,
    required String keyId,
    required String publicKey,
    required Abi abi,
    bool githubReleases = false,
  }) {
    try {
      final target = switch (abi) {
        Abi.androidArm64 => (OtaPlatform.android, OtaArchitecture.arm64),
        Abi.androidX64 => (OtaPlatform.android, OtaArchitecture.x64),
        Abi.windowsX64 => (OtaPlatform.windows, OtaArchitecture.x64),
        Abi.windowsArm64 => (OtaPlatform.windows, OtaArchitecture.arm64),
        _ => null,
      };
      if (target == null ||
          (channel == 'owner' && (abi != Abi.androidArm64 || githubReleases)) ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(publicKey)) {
        return null;
      }
      final bytes = base64Url.decode(base64Url.normalize(publicKey));
      if (bytes.length != 32 ||
          bytes.every((b) => b == 0) ||
          base64Url.encode(bytes).replaceAll('=', '') != publicKey) {
        return null;
      }
      final trust = OtaTrust(
        channel: OtaChannel.values.byName(channel),
        artifactOrigin: origin,
        webOrigin: webOrigin,
        keys: {keyId: bytes},
        githubReleases: githubReleases,
      );
      return OtaNativeConfiguration(
        trust: trust,
        platform: target.$1,
        architecture: target.$2,
      );
    } catch (_) {
      return null;
    }
  }
}

class OtaNativeSession implements OtaUpdatePanelSession {
  OtaNativeSession._(this.controller, this._store);
  @override
  final OtaNativeController controller;
  final OtaSqliteWatermarkStore _store;
  Future<void>? _closing;

  static Future<OtaNativeSession> open(
    OtaNativeConfiguration config, {
    Directory? supportDirectory,
    sqlite.DatabaseFactory? databaseFactory,
    OtaClientFactory? clientFactory,
    Future<String> Function()? ownerTokenProvider,
    DateTime Function()? clock,
  }) async {
    if ((config.trust.channel == OtaChannel.owner) !=
        (ownerTokenProvider != null)) {
      throw ArgumentError('Owner session requires its own authorization');
    }
    final support = supportDirectory ?? await getApplicationSupportDirectory();
    final root = Directory(path.join(support.path, 'skolary_updates_v1'));
    final staging = Directory(path.join(root.path, 'staging'));
    // Reject links at the paths the update service owns. The OS app support
    // directory itself is the platform-provided base.
    Future<void> ensureDirectory(Directory directory) async {
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) {
        await directory.create();
      } else if (type != FileSystemEntityType.directory) {
        throw StateError('Unexpected update directory');
      }
    }

    await ensureDirectory(root);
    await ensureDirectory(staging);
    final dbPath = path.join(root.path, OtaSqliteWatermarkStore.filename);
    final type = await FileSystemEntity.type(dbPath, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw StateError('Unexpected update database');
    }
    if (databaseFactory == null && config.platform == OtaPlatform.windows) {
      ffi.sqfliteFfiInit();
    }
    final store = await OtaSqliteWatermarkStore.open(
      factory:
          databaseFactory ??
          (config.platform == OtaPlatform.windows
              ? ffi.databaseFactoryFfi
              : sqlite.databaseFactory),
      databasePath: dbPath,
    );
    try {
      return OtaNativeSession._(
        OtaNativeController(
          transport: OtaNativeTransport(
            OtaGate(config.trust, store),
            clientFactory: clientFactory,
            ownerTokenProvider: ownerTokenProvider,
            dailyCatalogStore: store,
          ),
          stagingRoot: staging,
          inspector: const OtaPlatformInspector(),
          androidInstaller:
              config.platform == OtaPlatform.android &&
                  const bool.fromEnvironment('SKOLARY_OTA_INSTALL_HANDOFF') &&
                  !JStudiosAppVersion.nativePilotInspection
              ? const OtaAndroidInstaller()
              : null,
          windowsInstaller:
              config.platform == OtaPlatform.windows &&
                  const bool.fromEnvironment(
                    'SKOLARY_OTA_WINDOWS_INSTALL_HANDOFF',
                  ) &&
                  !JStudiosAppVersion.nativePilotInspection
              ? const OtaWindowsInstaller()
              : null,
          platform: config.platform,
          architecture: config.architecture,
          installedBuild: int.parse(JStudiosAppVersion.build),
          installedVersion: JStudiosAppVersion.name,
          clock: clock,
        ),
        store,
      );
    } catch (_) {
      await store.close();
      rethrow;
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      await controller.close();
    } finally {
      await _store.close();
    }
  }
}
