// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ota_gate.dart';
import 'ota_panel_model.dart';

/// One foreground update session per workspace. Successful checks are
/// calendar-day based. The controller restores a verified same-day offer
/// across restarts without a network request. Dismissal is session-only.
class OtaWorkspaceCoordinator extends ChangeNotifier {
  OtaWorkspaceCoordinator({
    required this.openSession,
    required this.safeToNotify,
    this.onAnalyticsResult,
    this.retryInterval = const Duration(minutes: 1),
    this.successRefreshInterval,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (retryInterval <= Duration.zero ||
        (successRefreshInterval != null &&
            successRefreshInterval! < retryInterval)) {
      throw ArgumentError('Invalid retry interval');
    }
  }

  final Future<OtaUpdatePanelSession> Function() openSession;
  final bool Function() safeToNotify;
  final ValueChanged<bool>? onAnalyticsResult;
  final Duration retryInterval;

  /// Null retains the normal once-per-calendar-day policy. The private
  /// owner channel can publish multiple builds per day and revalidates
  /// on each fresh workspace and at a bounded foreground interval.
  final Duration? successRefreshInterval;
  final DateTime Function() _clock;
  OtaUpdatePanelSession? _session;
  Future<void>? _checking;
  Future<void>? _closing;
  DateTime? _lastAttempt;
  String? _lastSuccessfulDay;
  DateTime? _lastSuccessfulCheck;
  Timer? _timer;
  bool _closed = false, _foreground = false, _failed = false;
  int? _announcedBuild;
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
    final day = otaLocalDay(now);
    final interval = successRefreshInterval;
    final success = _lastSuccessfulCheck;
    if (interval == null) {
      if (_lastSuccessfulDay == day) return Future.value();
    } else if (success != null &&
        !now.isBefore(success) &&
        now.difference(success) < interval) {
      return Future.value();
    }
    final last = _lastAttempt;
    if (last != null &&
        otaLocalDay(last) == day &&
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
        final attempt = _clock();
        _lastAttempt = attempt;
        if (automatic &&
            successRefreshInterval == null &&
            c is OtaDailyCheckModel &&
            c.phase == OtaPhase.idle) {
          final restored = await c.restoreDailyCheck();
          if (_closed || !_foreground) return;
          if (restored && _verifiedPhase(c.phase)) {
            debugPrint(
              'SKOLARY_OTA daily_cache_restored: ${c.phase.name} build=${c.manifest?.build}',
            );
            _lastSuccessfulDay = otaLocalDay(attempt);
            return;
          }
        }
        if (_closed || (automatic && !_foreground)) return;
        final checkedAt = _clock();
        _lastAttempt = checkedAt;
        await c.check();
        debugPrint(
          'SKOLARY_OTA network_check_result: ${c.phase.name} build=${c.manifest?.build}',
        );
        if (_verifiedPhase(c.phase)) {
          _lastSuccessfulDay = otaLocalDay(checkedAt);
          _lastSuccessfulCheck = checkedAt;
          _reportAnalytics(true);
        } else {
          _failed = c.phase == OtaPhase.failed || c.phase == OtaPhase.rejected;
          if (_failed) _reportAnalytics(false);
        }
      } catch (_) {
        debugPrint('SKOLARY_OTA check_failed');
        _lastAttempt = _clock();
        _failed = true;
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
