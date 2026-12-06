// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'ota_manifest.dart';
import 'ota_android_installer.dart';
import 'ota_windows_installer.dart';
import 'ota_native_transport.dart';
import 'ota_platform_inspection.dart';

import 'ota_panel_model.dart';
export 'ota_panel_model.dart';

/// Owns a single native update operation. No automatic download, installer
/// invocation, or modification of the running application.
class OtaNativeController extends ChangeNotifier
    implements OtaInstallModel, OtaDailyCheckModel {
  OtaNativeController({
    required this.transport,
    required this.stagingRoot,
    required this.platform,
    required this.architecture,
    required this.installedBuild,
    required this.installedVersion,
    this.inspector,
    this.androidInstaller,
    this.windowsInstaller,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final OtaNativeTransport transport;
  final OtaPlatformInspector? inspector;
  final OtaAndroidInstaller? androidInstaller;
  final OtaWindowsInstaller? windowsInstaller;
  bool _installing = false;
  bool _windowsLaunched = false;
  @override
  bool get canInstall =>
      !_windowsLaunched &&
      ((platform == OtaPlatform.android && androidInstaller != null) ||
          (platform == OtaPlatform.windows &&
              windowsInstaller?.available == true));
  final Directory stagingRoot;
  final OtaPlatform platform;
  final OtaArchitecture architecture;
  final int installedBuild;
  final String installedVersion;
  final DateTime Function() _clock;

  OtaPhase _phase = OtaPhase.idle;
  OtaDecision? _offer;
  OtaStagedArtifact? _staged;
  bool _cancelled = false;
  bool _closed = false;
  Future<void>? _operation;
  Future<void>? _closing;
  int _received = 0;
  int _total = 0;

  @override
  OtaPhase get phase => _phase;
  @override
  OtaManifest? get manifest => _offer?.manifest;
  @override
  int get received => _received;
  @override
  int get total => _total;
  @override
  bool get busy => _operation != null;
  @override
  bool get cancellable =>
      _phase == OtaPhase.checking || _phase == OtaPhase.downloading;
  bool get hasStagedArtifact => _staged != null;

  void _emit(OtaPhase next) {
    _phase = next;
    if (!_closed) notifyListeners();
  }

  Future<void> _discard() async {
    final staged = _staged;
    if (staged != null) {
      await staged.discard();
      _staged = null;
    }
  }

  Future<void> _run(Future<void> Function() work) {
    if (_closed || _windowsLaunched) return Future.value();
    final pending = _operation;
    if (pending != null) return pending;
    _cancelled = false;
    final done = Completer<void>();
    _operation = done.future;
    unawaited(() async {
      try {
        await work();
      } on OtaTransferException catch (error) {
        _offer = null;
        _emit(
          error.failure == OtaTransferFailure.cancelled
              ? OtaPhase.idle
              : OtaPhase.failed,
        );
      } catch (_) {
        _offer = null;
        _emit(OtaPhase.failed);
      } finally {
        _operation = null;
        if (!_closed) notifyListeners();
        done.complete();
      }
    }());
    return done.future;
  }

  @override
  Future<void> check() => _run(() async {
    _offer = null;
    _received = 0;
    _total = 0;
    _emit(OtaPhase.checking);
    await _discard();
    final decision = await transport.check(
      now: _clock(),
      platform: platform,
      architecture: architecture,
      installedBuild: installedBuild,
      installedVersion: installedVersion,
      cancelled: () => _cancelled || _closed,
    );
    if (_cancelled || _closed) {
      _emit(OtaPhase.idle);
      return;
    }
    _acceptDecision(decision);
  });

  @override
  Future<bool> restoreDailyCheck() async {
    if (_closed || busy || _phase != OtaPhase.idle) return false;
    var restored = false;
    await _run(() async {
      final decision = await transport.restoreDaily(
        now: _clock(),
        platform: platform,
        architecture: architecture,
        installedBuild: installedBuild,
        installedVersion: installedVersion,
      );
      if (_cancelled || _closed || decision == null) return;
      _acceptDecision(decision);
      restored = true;
    });
    return restored;
  }

  void _acceptDecision(OtaDecision decision) {
    _offer = decision;
    _emit(switch (decision.status) {
      OtaStatus.current => OtaPhase.current,
      OtaStatus.available => OtaPhase.available,
      OtaStatus.manualUpgradeRequired => OtaPhase.manualUpgradeRequired,
      OtaStatus.unavailable => OtaPhase.unavailable,
      OtaStatus.rejected => OtaPhase.rejected,
    });
  }

  @override
  Future<void> download() {
    if (_closed || busy || _phase != OtaPhase.available || _offer == null) {
      return Future.value();
    }
    return _run(() async {
      final offer = _offer!;
      _received = 0;
      _total = offer.artifact!.bytes;
      _emit(OtaPhase.downloading);
      final result = await transport.stage(
        offer,
        stagingRoot,
        cancelled: () => _cancelled || _closed,
        progress: (received, total) {
          _received = received;
          _total = total;
          if (!_closed) notifyListeners();
        },
      );
      _staged = result;
      if (_cancelled || _closed) {
        await _discard();
        _emit(OtaPhase.idle);
        return;
      }
      _emit(OtaPhase.staged);
    });
  }

  @override
  void cancel() {
    if (cancellable) _cancelled = true;
  }

  @override
  Future<bool> verifyStagedForInstallation() async =>
      await inspectStagedForInstall() == OtaInstallInspection.compatible;

  /// Inspect the installed platform identity and exact signed artifact without
  /// launching anything. Serialize with download, close and discard.
  Future<OtaInstallInspection> inspectStagedForInstall() async {
    if (_closed ||
        busy ||
        _phase != OtaPhase.staged ||
        _offer?.manifest == null) {
      return OtaInstallInspection.notStaged;
    }
    final adapter = inspector;
    if (adapter == null) return OtaInstallInspection.unavailable;
    final staged = _staged!;
    final manifest = _offer!.manifest!;
    var result = OtaInstallInspection.unavailable;
    await _run(() async {
      try {
        await _verifyStaged(staged);
        if (_closed) return;
        debugPrint('SKOLARY_OTA inspection_begin');
        result = await adapter.inspect(
          staged: staged,
          manifest: manifest,
          platform: platform,
          architecture: architecture,
          installedBuild: installedBuild,
        );
        await _verifyStaged(staged);
        if (_closed) {
          result = OtaInstallInspection.notStaged;
        }
      } catch (_) {
        result = OtaInstallInspection.integrityFailed;
        await _discard();
        _offer = null;
        _emit(OtaPhase.rejected);
      }
    });
    debugPrint('SKOLARY_OTA inspection_result: ${result.name}');
    return result;
  }

  Future<void> _verifyStaged(OtaStagedArtifact staged) async {
    await transport.requireCurrent(staged.watermark);
    if (await FileSystemEntity.type(staged.file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw StateError('Staged artifact missing');
    }
    await verifyOtaArtifact(staged.file.openRead(), staged.artifact);
    await transport.requireCurrent(staged.watermark);
  }

  /// Last check before a future platform-specific handoff. This does not
  /// authorize installation; the OS signer and installed state must also be
  /// verified by that adapter. No executable path is returned to the UI.
  Future<bool> recheckStaged() async {
    if (_closed || busy || _phase != OtaPhase.staged) return false;
    final staged = _staged!;
    var valid = false;
    await _run(() async {
      try {
        await _verifyStaged(staged);
        valid = !_closed;
      } catch (_) {
        await _discard();
        _offer = null;
        _emit(OtaPhase.rejected);
      }
    });
    return valid;
  }

  @override
  Future<void> discard() => _run(() async {
    await _discard();
    _offer = null;
    _received = 0;
    _total = 0;
    _emit(OtaPhase.idle);
  });

  @override
  Future<OtaInstallOutcome> installStaged(bool Function() stillSafe) async {
    if (!canInstall ||
        _closed ||
        busy ||
        _phase != OtaPhase.staged ||
        _offer?.manifest == null ||
        _staged == null ||
        !stillSafe()) {
      return OtaInstallOutcome.notReady;
    }
    final staged = _staged!;
    final manifest = _offer!.manifest!;
    var outcome = OtaInstallOutcome.notReady;
    await _run(() async {
      _installing = true;
      try {
        try {
          await _verifyStaged(staged);
        } catch (_) {
          await _discard();
          _offer = null;
          _emit(OtaPhase.rejected);
          return;
        }
        if (_closed || _cancelled || !stillSafe()) return;
        bool safe() => !_closed && !_cancelled && stillSafe();
        if (platform == OtaPlatform.windows) {
          var currentFailed = false;
          outcome = await windowsInstaller!.install(
            staged: staged,
            manifest: manifest,
            architecture: architecture,
            installedBuild: installedBuild,
            stillSafe: safe,
            verifyCurrent: () async {
              try {
                await _verifyStaged(staged);
              } catch (_) {
                currentFailed = true;
                rethrow;
              }
            },
          );
          if (currentFailed) {
            outcome = OtaInstallOutcome.notReady;
            await _discard();
            _offer = null;
            _emit(OtaPhase.rejected);
          }
          if (outcome == OtaInstallOutcome.launched) {
            _windowsLaunched = true;
            _offer = null;
            _emit(OtaPhase.idle);
          }
        } else {
          outcome = await androidInstaller!.install(
            staged: staged,
            manifest: manifest,
            architecture: architecture,
            installedBuild: installedBuild,
            stillSafe: safe,
          );
        }
        // A terminal success callback is not the installed build of this
        // process. Remove its staged file; the next process uses its own version.
        if (outcome == OtaInstallOutcome.completed) {
          await _discard();
          _offer = null;
          _emit(OtaPhase.idle);
        }
      } finally {
        _installing = false;
      }
    });
    return outcome;
  }

  @override
  Future<bool> cancelInstallation() async {
    if (!_installing) return true;
    _cancelled = true;
    return platform == OtaPlatform.windows
        ? await windowsInstaller?.cancel() ?? false
        : await androidInstaller?.cancel() ?? false;
  }

  @override
  Future<bool> openSourceSettings() async {
    if (!canInstall || _closed || busy || _phase != OtaPhase.staged) {
      return false;
    }
    return await androidInstaller?.openSourceSettings() ?? false;
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _cancelled = true;
    if (_installing) await cancelInstallation();
    await _operation;
    try {
      // The new setup process owns the checked EXE until it exits. Do not
      // delete it during the old process's ordinary shutdown.
      if (!_windowsLaunched) await _discard();
    } finally {
      super.dispose();
    }
  }
}
