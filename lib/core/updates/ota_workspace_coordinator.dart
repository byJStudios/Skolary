// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ota_panel_model.dart';

/// One fresh check per workspace and on a new local day. Only failures need automatic retries.
class OtaWorkspaceCoordinator extends ChangeNotifier {
  OtaWorkspaceCoordinator({
    required this.openSession,
    required this.safeToNotify,
    this.onAnalyticsResult,
    this.retryInterval = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (retryInterval <= Duration.zero) {
      throw ArgumentError('Invalid retry interval');
    }
  }

  final Future<OtaUpdatePanelSession> Function() openSession;
  final bool Function() safeToNotify;
  final ValueChanged<bool>? onAnalyticsResult;
  final Duration retryInterval;

  final DateTime Function() _clock;
  OtaUpdatePanelSession? _session;
  Future<void>? _checking;
  Future<void>? _closing;
  DateTime? _lastAttempt;
  DateTime? get lastAttempt => _lastAttempt;
  DateTime? _verifiedAt;
  Timer? _timer;
  bool _closed = false, _foreground = false, _failed = false;
  int? _announcedBuild;
  bool get pendingNotice =>
      controller?.phase == OtaPhase.available &&
      controller?.manifest?.build != _announcedBuild;
  OtaUpdatePanelModel? get controller => _session?.controller;
  bool get checking => _checking != null;
  bool get failed => _failed;

  void _reportAnalytics(bool ok) {
    if (_closed) return;
    try {
      onAnalyticsResult?.call(ok);
    } catch (_) {}
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  void start({required bool foreground}) {
    if (_closed || _timer != null) return;
    _foreground = foreground;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(checkAutomatically());
      if (_foreground && controller?.phase == OtaPhase.available) _changed();
    });
    unawaited(checkAutomatically());
  }

  void setForeground(bool foreground) {
    if (_closed) return;
    _foreground = foreground;
    if (foreground) {
      unawaited(checkAutomatically());
      _changed();
    }
  }

  bool _verifiedPhase(OtaPhase phase) => switch (phase) {
    OtaPhase.current ||
    OtaPhase.available ||
    OtaPhase.manualUpgradeRequired ||
    OtaPhase.unavailable => true,
    _ => false,
  };

  Future<void> checkAutomatically() {
    if (_closed || !_foreground) return Future.value();
    if (_checking != null) return _checking!;
    final now = _clock();
    final verified = _verifiedAt;
    if (verified != null &&
        verified.year == now.year &&
        verified.month == now.month &&
        verified.day == now.day) {
      return Future.value();
    }
    final last = _lastAttempt;
    if (_failed &&
        last != null &&
        !now.isBefore(last) &&
        now.difference(last) < retryInterval) {
      return Future.value();
    }
    return _check(automatic: true);
  }

  /// An explicit visible UI action is independent of the last lifecycle
  /// notification. Background polling is still restricted to the foreground.
  Future<void> check() {
    debugPrint('SKOLARY_OTA manual_check foreground=$_foreground');
    return _check(automatic: false);
  }

  Future<void> _check({required bool automatic}) {
    if (_closed || (automatic && !_foreground)) return Future.value();
    if (_checking != null) return _checking!;
    if (controller?.busy == true || controller?.phase == OtaPhase.staged) {
      return Future.value();
    }
    final done = Completer<void>();
    _checking = done.future;
    _failed = false;
    _changed();
    unawaited(() async {
      try {
        if (_session == null) {
          final session = await openSession();
          if (_closed) {
            await session.close();
            return;
          }
          _session = session;
          session.controller.addListener(_changed);
        }
        if (_closed || (automatic && !_foreground)) return;
        final c = controller!;
        _lastAttempt = _clock();
        await c.check();
        debugPrint(
          'SKOLARY_OTA network_check_result: ${c.phase.name} build=${c.manifest?.build}',
        );
        if (_verifiedPhase(c.phase)) {
          _verifiedAt = _lastAttempt;
          _reportAnalytics(true);
        } else {
          _failed = c.phase == OtaPhase.failed || c.phase == OtaPhase.rejected;
          if (_failed) {
            _verifiedAt = null;
            _reportAnalytics(false);
          }
        }
      } catch (_) {
        debugPrint('SKOLARY_OTA check_failed');
        _lastAttempt = _clock();
        _failed = true;
        _verifiedAt = null;
        _reportAnalytics(false);
      } finally {
        _checking = null;
        _changed();
        done.complete();
      }
    }());
    return done.future;
  }

  /// Consume an announcement only when its workspace is visible and safe.
  /// Does not navigate, open a dialog or mutate school data.
  int? takeAnnouncement() {
    if (_closed || !_foreground || !safeToNotify()) return null;
    final c = controller;
    if (c?.phase != OtaPhase.available || c!.busy || checking) return null;
    final build = c.manifest?.build;
    if (build == null || build == _announcedBuild) return null;
    _announcedBuild = build;
    return build;
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    if (controller?.cancellable == true) controller!.cancel();
    try {
      await _checking;
      final session = _session;
      _session = null;
      if (session != null) {
        session.controller.removeListener(_changed);
        await session.close();
      }
    } finally {
      super.dispose();
    }
  }
}
