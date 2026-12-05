// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:flutter/foundation.dart';

import 'ota_manifest.dart';

enum OtaPhase {
  idle,
  checking,
  current,
  available,
  manualUpgradeRequired,
  unavailable,
  rejected,
  downloading,
  staged,
  failed,
}

abstract interface class OtaUpdatePanelModel implements Listenable {
  OtaPhase get phase;
  OtaManifest? get manifest;
  int get received;
  int get total;
  bool get busy;
  bool get cancellable;
  Future<void> check();
  Future<void> download();
  Future<void> discard();
  void cancel();
}

abstract interface class OtaDailyCheckModel implements OtaUpdatePanelModel {
  Future<bool> restoreDailyCheck();
}

abstract interface class OtaStagedInspectionModel
    implements OtaUpdatePanelModel {
  Future<bool> verifyStagedForInstallation();
}

enum OtaInstallOutcome {
  completed,
  launched,
  cancelled,
  sourcePermissionRequired,
  failed,
  unavailable,
  ended,
  notReady,
}

abstract interface class OtaInstallModel implements OtaStagedInspectionModel {
  bool get canInstall;
  Future<OtaInstallOutcome> installStaged(bool Function() stillSafe);
  Future<bool> cancelInstallation();
  Future<bool> openSourceSettings();
}

abstract interface class OtaUpdatePanelSession {
  OtaUpdatePanelModel get controller;
  Future<void> close();
}
