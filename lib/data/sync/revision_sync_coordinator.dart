import 'dart:async';

import 'package:flutter/widgets.dart';

import 'revision_replica_service.dart';
import 'sync_drain_gate.dart';
import '../../core/updates/update_pause_lease.dart';

typedef RevisionStep = Future<RevisionReplicaResult> Function();

/// Common foreground scheduler for all platforms. It never prompts for
/// consent, never runs in the background, and never retries a write itself.
/// An account/session owner must supply the guarded, account-bound runner.
class RevisionSyncCoordinator extends ChangeNotifier
    with WidgetsBindingObserver {
  RevisionSyncCoordinator({
    required this.runStep,
    required Stream<void> changes,
    required this.sessionActive,
    this.onAnalyticsResult,
    this.pollInterval = const Duration(seconds: 75),
    this.debounce = const Duration(seconds: 2),
    bool startEnabled = true,
  }) {
    _enabled = startEnabled;
    WidgetsBinding.instance.addObserver(this);
    _subscription = changes.listen((_) {
      if (_closed) return;
      final changed = !_dirty;
      _dirty = true;
      _schedule();
      if (changed) notifyListeners();
    });
    _poll = Timer.periodic(pollInterval, (_) => unawaited(check()));
    if (_enabled) unawaited(Future<void>.microtask(check));
  }
  final RevisionStep runStep;
  final bool Function() sessionActive;
  final ValueChanged<bool>? onAnalyticsResult;
  final Duration pollInterval, debounce;
  late final StreamSubscription<void> _subscription;
  late final Timer _poll;
  Timer? _timer;
  bool _enabled = false,
      _active = true,
      _closed = false,
      _busy = false,
      _dirty = false;
  final _updateDrain = SyncDrainGate();
  bool _requested = false;
  int _revision = 0;
  int _generation = 0;
  RevisionReplicaResult? _result;
  DateTime? _lastConfirmed;
  bool get enabled => _enabled;
  bool get busy => _busy;
  bool get dirty => _dirty;
  int get revision => _revision;
  RevisionReplicaResult? get result => _result;
  DateTime? get lastConfirmed => _lastConfirmed;
  bool get canRun =>
      !_closed &&
      _enabled &&
      _active &&
      !_updateDrain.paused &&
      sessionActive();

  UpdatePauseLease? pauseForUpdate() {
    if (_closed || !sessionActive()) return null;
    final lease = _updateDrain.tryPause(
      onRelease: () {
        if (canRun) unawaited(check());
      },
    );
    if (lease != null) _timer?.cancel();
    return lease;
  }

  void _schedule() {
    if (!canRun || _busy) return;
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(check()));
  }

  void setEnabled(bool value) {
    if (_closed || _updateDrain.paused || _enabled == value) return;
    _enabled = value;
    _generation++;
    if (!value) {
      _timer?.cancel();
      _requested = false;
      _result = null;
      _lastConfirmed = null;
    }
    notifyListeners();
    if (value) unawaited(check());
  }

  void _report(RevisionReplicaStatus status) {
    try {
      if (status == RevisionReplicaStatus.current) {
        onAnalyticsResult?.call(true);
      }
      if (status == RevisionReplicaStatus.blocked) {
        onAnalyticsResult?.call(false);
      }
    } catch (_) {}
  }

  Future<void> check() async {
    if (!canRun) return;
    if (_busy) {
      _requested = true;
      return;
    }
    if (!_updateDrain.tryBegin()) return;
    _timer?.cancel();
    _busy = true;
    final generation = _generation;
    final wasDirty = _dirty;
    _dirty = false;
    _requested = false;
    notifyListeners();
    try {
      final result = await runStep();
      if (_closed) return;
      if (_enabled && sessionActive() && generation == _generation) {
        if (result.imported) _revision++;
        _result = result;
        _report(result.status);
        if (result.status == RevisionReplicaStatus.current && !_dirty) {
          _lastConfirmed = DateTime.now();
        }
        if (result.status != RevisionReplicaStatus.current) {
          _dirty = _dirty || wasDirty;
        }
      } else {
        _dirty = _dirty || wasDirty;
        if (!sessionActive()) {
          _result = null;
          _lastConfirmed = null;
        }
      }
    } catch (error) {
      if (!_closed) {
        _dirty = _dirty || wasDirty;
        if (!sessionActive()) {
          _result = null;
          _lastConfirmed = null;
        } else if (_enabled && generation == _generation) {
          _result = RevisionReplicaResult.blocked(error);
          _report(RevisionReplicaStatus.blocked);
        }
      }
    } finally {
      _busy = false;
      _updateDrain.finish();
      if (!_closed) {
        notifyListeners();
        // One successful progress step may require a subsequent step, e.g.
        // publish merge -> receive -> current. Conflicts/pending failures
        // wait for the next poll or explicit user action, not a tight loop.
        final status = _result?.status;
        if (canRun &&
            ((generation != _generation && _requested) ||
                status == RevisionReplicaStatus.published ||
                status == RevisionReplicaStatus.received ||
                (status == RevisionReplicaStatus.current &&
                    (_dirty || _requested)))) {
          _schedule();
        }
      }
    }
  }

  void onOverviewEntered() => unawaited(check());
  void onNetworkRestored() => unawaited(check());
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final previous = _active;
    _active = state == AppLifecycleState.resumed;
    if (!_active) _timer?.cancel();
    if (_active && !previous) unawaited(check());
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    unawaited(_updateDrain.seal());
    _timer?.cancel();
    _poll.cancel();
    unawaited(_subscription.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
