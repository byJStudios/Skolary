import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/updates/update_pause_lease.dart';
import 'private_web_receive_service.dart';
import 'sync_drain_gate.dart';

typedef PrivateWebReceiveRunner = Future<PrivateWebReceiveResult> Function({
  required bool interactive,
  required bool Function() sessionActive,
  required bool Function() mayImport,
});

/// The overview and settings have no inline school-record editor. A modal
/// route must still be closed before applying a snapshot.
bool privateWebSyncSafeModule(int index) => index == 0 || index == 5;

/// School-data sync scheduler. Startup is silent; permission prompts
/// require user interaction. Imports defer while a school module is edited.
class PrivateWebReceiveCoordinator extends ChangeNotifier
    with WidgetsBindingObserver {
  PrivateWebReceiveCoordinator({
    required this.run,
    required this.canImport,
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
  final _revisionDrain = SyncDrainGate();
  bool get revisionQuiescent => !_closed && _revisionDrain.quiescent;
  late final Timer _timer;
  bool _enabled = false, _busy = false, _closed = false, _active = true;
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

  Future<void> check({bool interactive = false}) async {
    if (_closed || !_enabled || _busy || (!_active && !interactive)) return;
    if (!interactive && !canImport()) return;
    if (!_revisionDrain.tryBegin()) return;
    _busy = true;
    notifyListeners();
    try {
      final result = await run(
        interactive: interactive,
        sessionActive: () => !_closed && _enabled,
        mayImport: () => !_closed && _enabled && _active && canImport(),
      );
      if (!_closed && result.imported) _revision++;
      if (!_closed && _enabled) _result = result;
    } catch (_) {
      if (!_closed && _enabled) {
        _result = const PrivateWebReceiveResult(
          PrivateWebReceiveStatus.blocked,
        );
      }
    } finally {
      _busy = false;
      _revisionDrain.finish();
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
    final wasActive = _active;
    _active = state == AppLifecycleState.resumed;
    if (_active && !wasActive && !_closed && _enabled) {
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
