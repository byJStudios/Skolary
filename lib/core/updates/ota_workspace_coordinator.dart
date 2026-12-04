// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ota_panel_model.dart';

/// One foreground update session per workspace. Automatic operations only
/// check signed metadata. Downloads remain explicit UI actions.
class OtaWorkspaceCoordinator extends ChangeNotifier {
  OtaWorkspaceCoordinator({
    required this.openSession,
    required this.safeToNotify,
    this.interval = const Duration(hours: 6),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (interval <= Duration.zero) throw ArgumentError('Invalid poll interval');
  }
  final Future<OtaUpdatePanelSession> Function() openSession;
  final bool Function() safeToNotify;
  final Duration interval;
  final DateTime Function() _clock;
  OtaUpdatePanelSession? _session;
  Future<void>? _checking;
  Future<void>? _closing;
  DateTime? _lastAttempt;
  Timer? _timer;
  bool _closed = false, _foreground = false, _failed = false;
  int? _announcedBuild;
  OtaUpdatePanelModel? get controller => _session?.controller;
  bool get checking => _checking != null;
  bool get failed => _failed;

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
    if (foreground) unawaited(checkAutomatically());
  }

  Future<void> checkAutomatically() {
    if (_closed || !_foreground) return Future.value();
    final last = _lastAttempt;
    final now = _clock();
    if (last != null &&
        !now.isBefore(last) &&
        now.difference(last) < interval) {
      return Future.value();
    }
    final c = controller;
    // Refresh offers periodically, but never discard a staged update or interrupt a transfer.
    if (c != null &&
        (c.busy ||
            c.phase == OtaPhase.staged ||
            c.phase == OtaPhase.downloading)) {
      return Future.value();
    }
    return check();
  }

  Future<void> check() {
    if (_closed || !_foreground) return Future.value();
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
        if (!_closed && _foreground) {
          _lastAttempt = _clock();
          await controller!.check();
        }
      } catch (_) {
        _lastAttempt = _clock();
        _failed = true;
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
    if (c?.phase != OtaPhase.available || c!.busy) return null;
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
