import 'dart:async';

import '../../core/updates/update_pause_lease.dart';

/// Permanently seal a local sync owner and wait for its dispatched operation.
/// Never restart a legacy writer as an implicit fallback after cutover.
/// Temporary update pauses use a separate, owner-bound reservation.
class SyncDrainGate {
  bool _sealed = false, _running = false;
  Completer<void>? _drained;
  _TemporarySyncPause? _pause;
  bool get sealed => _sealed;
  bool get paused => _pause != null;
  bool get quiescent => _sealed && !_running;

  bool tryBegin() {
    if (_sealed || _running || paused) return false;
    _running = true;
    return true;
  }

  void finish() {
    if (!_running) throw StateError('Sync owner is not running.');
    _running = false;
    _drained?.complete();
    _drained = null;
  }

  Future<void> _waitForIdle() {
    if (!_running) return Future<void>.value();
    return (_drained ??= Completer<void>()).future;
  }

  UpdatePauseLease? tryPause({void Function()? onRelease}) {
    if (_sealed || paused) return null;
    final lease = _TemporarySyncPause(this, _waitForIdle(), onRelease);
    _pause = lease;
    return lease;
  }

  Future<void> seal() {
    _sealed = true;
    _pause = null;
    return _waitForIdle();
  }
}

class _TemporarySyncPause implements UpdatePauseLease {
  _TemporarySyncPause(this._gate, this.drained, this._onRelease);
  final SyncDrainGate _gate;
  final void Function()? _onRelease;
  @override
  final Future<void> drained;
  @override
  bool get active => !_gate._sealed && identical(_gate._pause, this);
  @override
  bool get quiescent => active && !_gate._running;
  @override
  void release() {
    if (!active) return;
    _gate._pause = null;
    _onRelease?.call();
  }
}
