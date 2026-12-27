import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/updates/update_pause_lease.dart';
import 'private_web_receive_service.dart';
import 'graph_client.dart';
import 'sync_drain_gate.dart';

typedef PrivateWebReceiveRunner = Future<PrivateWebReceiveResult> Function({
  required bool interactive,
  required bool Function() sessionActive,
  required bool Function() mayImport,
});

/// School-data sync scheduler. Startup is silent; permission prompts
/// require user interaction. Imports defer while a school module is edited.
class PrivateWebReceiveCoordinator extends ChangeNotifier
    with WidgetsBindingObserver {
  PrivateWebReceiveCoordinator({
    required this.run,
    required this.canImport,
    this.onAnalyticsResult,
    Duration pollInterval = const Duration(seconds: 75),
    bool startEnabled = false,
  }) {
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(pollInterval, (_) {
      if (_active && canImport()) unawaited(check());
    });
    if (startEnabled) {
      _enabled = true;
      unawaited(Future<void>.microtask(check));
    }
  }
  final PrivateWebReceiveRunner run;
  final bool Function() canImport;
  final ValueChanged<bool>? onAnalyticsResult;
  final _revisionDrain = SyncDrainGate();
  bool get revisionQuiescent => !_closed && _revisionDrain.quiescent;
  late final Timer _timer;
  bool _enabled = false, _busy = false, _closed = false, _active = true;
  bool _manualBusy = false;
  Completer<void>? _operationDone;
  AppLifecycleState _lastLifecycle = AppLifecycleState.resumed;
  bool get manualBusy => _manualBusy;
  PrivateWebReceiveResult? _result;
  bool _retryAfterResume = false;
  int _revision = 0;
  bool get enabled => _enabled;
  bool get busy => _busy;
  PrivateWebReceiveResult? get result => _result;
  int get revision => _revision;

  /// Temporarily stop new receives, let admitted work finish, and resume
  /// normally if update preparation is cancelled. Never seal the revision lane.
  UpdatePauseLease? pauseForUpdate() {
    if (_closed) return null;
    return _revisionDrain.tryPause(
      onRelease: () {
        if (!_closed && _enabled && _active && canImport()) {
          unawaited(Future<void>.microtask(check));
        }
      },
    );
  }

  /// Stop the legacy receive scheduler and drain an in-flight import before
  /// a revision replica may use the same local school repository.
  Future<bool> suspendForRevision() async {
    if (_closed) return false;
    _timer.cancel();
    await _revisionDrain.seal();
    if (_closed) return false;
    _enabled = false;
    _retryAfterResume = false;
    _result = null;
    notifyListeners();
    return revisionQuiescent;
  }

  Future<void> enable() async {
    if (_closed || _busy || _revisionDrain.sealed) return;
    _enabled = true;
    await check(interactive: true);
  }

  void disable() {
    if (_closed) return;
    _enabled = false;
    _retryAfterResume = false;
    _result = null;
    notifyListeners();
  }

  /// An explicit retry is not restricted to the silent startup path.
  Future<void> syncNow({bool reconnect = false}) => check(
    interactive:
        reconnect ||
        result?.status == PrivateWebReceiveStatus.authorizationRequired,
    userInitiated: true,
  );

  Future<void> check({
    bool interactive = false,
    bool userInitiated = false,
  }) async {
    if (_closed || !_enabled) return;
    if (_busy) {
      // A manual tap joins an already running background check visibly.
      if (userInitiated && !_manualBusy) {
        _manualBusy = true;
        notifyListeners();
      }
      // A manual refresh must await the admitted operation, not immediately
      // reload stale dashboard records. Never queue a new interactive popup.
      if (userInitiated) await _operationDone?.future;
      return;
    }
    if (!_active && !interactive) {
      if (userInitiated) {
        _result = const PrivateWebReceiveResult(PrivateWebReceiveStatus.paused);
        notifyListeners();
      }
      return;
    }
    if (!interactive && !userInitiated && !canImport()) return;
    if (!_revisionDrain.tryBegin()) return;
    _busy = true;
    final done = _operationDone = Completer<void>();
    _manualBusy = userInitiated || interactive;
    notifyListeners();
    try {
      final result = await run(
        interactive: interactive,
        sessionActive: () => !_closed && _enabled,
        mayImport: () => !_closed && _enabled && _active && canImport(),
      );
      if (!_closed && result.imported) _revision++;
      if (!_closed && _enabled) _result = result;
    } catch (error) {
      if (!_closed && _enabled) {
        _result = PrivateWebReceiveResult(
          error is JStudiosV080GraphUnauthorized
              ? PrivateWebReceiveStatus.authorizationRequired
              : PrivateWebReceiveStatus.blocked,
          connectionInterrupted: isSyncConnectionFailure(error),
          diagnosticCode: 'W01',
        );
      }
    } finally {
      if (!_closed && _enabled) {
        try {
          final status = _result?.status;
          if (status == PrivateWebReceiveStatus.current ||
              status == PrivateWebReceiveStatus.received) {
            onAnalyticsResult?.call(true);
          }
          if (status == PrivateWebReceiveStatus.blocked) {
            onAnalyticsResult?.call(false);
          }
        } catch (_) {}
      }
      _busy = false;
      _manualBusy = false;
      _revisionDrain.finish();
      _operationDone = null;
      done.complete();
      if (!_closed) notifyListeners();
      final retry = _retryAfterResume;
      _retryAfterResume = false;
      if (retry &&
          _result?.status == PrivateWebReceiveStatus.paused &&
          !_closed &&
          _enabled &&
          _active &&
          canImport()) {
        unawaited(Future<void>.microtask(check));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final previous = _lastLifecycle;
    final wasActive = _active;
    _lastLifecycle = state;
    // Installed web apps may remain visible in the inactive state. Hidden,
    // paused and detached pages still cannot import or commit.
    _active =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_active &&
        (!wasActive ||
            (state == AppLifecycleState.resumed && previous != state)) &&
        !_closed &&
        _enabled) {
      if (_busy) {
        _retryAfterResume = true;
      } else {
        unawaited(Future<void>.microtask(check));
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _enabled = false;
    _timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
