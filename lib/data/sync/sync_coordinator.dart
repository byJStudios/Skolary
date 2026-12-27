import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/widgets.dart';

import '../school_repository.dart';
import 'sync_service.dart';
import 'sync_drain_gate.dart';
import '../../core/updates/update_pause_lease.dart';
import '../../core/microsoft_auth.dart';

/// One foreground coordinator per account. A repository lease keeps the
/// account database available; committed writes trigger a debounced sync.
class JStudiosV080SyncCoordinator extends ChangeNotifier
    with WidgetsBindingObserver {
  JStudiosV080SyncCoordinator({
    required this.user,
    this.canAutoImport,
    this.onAnalyticsResult,
  }) {
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 6), (_) => _tick());
    unawaited(Future<void>.microtask(synchronize));
  }

  final MicrosoftUser user;
  final bool Function()? canAutoImport;
  final ValueChanged<bool>? onAnalyticsResult;
  late final JStudiosV080SyncService _service = JStudiosV080SyncService(
    user: user,
    repositoryProvider: () => _monitor!.share(),
  );
  final _revisionDrain = SyncDrainGate();
  bool get revisionQuiescent =>
      !_closed && !_dialogOpen && _revisionDrain.quiescent;
  Timer? _timer;
  Timer? _debounce;
  JStudiosSchoolRepository? _monitor;
  StreamSubscription<void>? _changes;
  JStudiosV080SyncResult? _result;
  DateTime? _lastAttempt;
  DateTime? _lastFinished;
  DateTime? _lastSuccessful;
  bool _overviewRequested = false;
  bool _dirty = false;
  bool _busy = false;
  bool _dialogOpen = false;
  bool _active = true;
  bool _closed = false;
  int _revision = 0;

  bool get busy => _busy;
  // Background runs re-check mayImport inside the repository transaction.
  // Exclusive manual conflict resolution still owns the edit gate.
  bool _background = false;
  bool get exclusive => _busy && !_background;
  bool get conflictDialogOpen => _dialogOpen;
  JStudiosV080SyncResult? get result => _result;
  JStudiosV080SyncStatus get status =>
      _result?.status ?? JStudiosV080SyncStatus.unverified;
  DateTime? get lastAttempt => _lastAttempt;
  DateTime? get lastSuccessful => _lastSuccessful;
  int get revision => _revision;

  static bool shouldSyncOnOverview(JStudiosV080SyncStatus status) =>
      status == JStudiosV080SyncStatus.cloudPending;

  static bool shouldPollCloud(DateTime? finished, DateTime now) =>
      finished == null ||
      now.difference(finished) >= const Duration(seconds: 75);

  Future<void> _ensureMonitor() async {
    if (_monitor != null || _closed) return;
    final elapsed = Stopwatch()..start();
    final repository = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      onPhase: (phase) => _phase(phase, elapsed),
    );
    if (_closed) {
      await repository.close();
      return;
    }
    _monitor = repository;
    _changes = repository.changes.listen((_) => _onCommittedWrite());
    developer.log(
      'SQLite bereit (${elapsed.elapsedMilliseconds} ms)',
      name: 'JStudios.Sync',
    );
  }

  void _phase(String phase, Stopwatch elapsed) {
    developer.log(
      '$phase (${elapsed.elapsedMilliseconds} ms)',
      name: 'JStudios.Sync',
    );
    if (_closed) return;
    _result = JStudiosV080SyncResult(
      status: JStudiosV080SyncStatus.checking,
      message: phase,
    );
    notifyListeners();
  }

  void _onCommittedWrite() {
    if (_closed) return;
    _dirty = true;
    if (_busy ||
        _dialogOpen ||
        !_active ||
        _revisionDrain.sealed ||
        _revisionDrain.paused) {
      return;
    }
    if (status != JStudiosV080SyncStatus.conflict) {
      _result = const JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.localPending,
        message: 'Lokale Änderungen gespeichert. Abgleich wird vorbereitet.',
        outcome: NativeSyncOutcome.nativeEditsSaved,
      );
      notifyListeners();
    }
    _scheduleDirty();
  }

  void _scheduleDirty() {
    if (_closed ||
        _revisionDrain.sealed ||
        _revisionDrain.paused ||
        !_active ||
        _busy ||
        _dialogOpen ||
        !_dirty) {
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () {
      unawaited(synchronize());
    });
  }

  Future<void> onOverviewEntered() async {
    if (_closed ||
        _revisionDrain.sealed ||
        _revisionDrain.paused ||
        !_active ||
        _dialogOpen) {
      return;
    }
    if (_busy) {
      _overviewRequested = true;
      return;
    }
    if (shouldSyncOnOverview(status)) await synchronize();
  }

  void _finish() {
    _lastFinished = DateTime.now();
    _busy = false;
    _background = false;
    _revisionDrain.finish();
    if (_closed) return;
    final retryImport =
        _overviewRequested &&
        _active &&
        !_dialogOpen &&
        (canAutoImport?.call() ?? true) &&
        shouldSyncOnOverview(status);
    _overviewRequested = false;
    if (_dirty && status == JStudiosV080SyncStatus.current) {
      _result = const JStudiosV080SyncResult(
        status: JStudiosV080SyncStatus.localPending,
        message: 'Neue lokale Änderungen warten auf den nächsten Abgleich.',
        outcome: NativeSyncOutcome.nativeNextEdits,
      );
    }
    notifyListeners();
    if (retryImport) {
      unawaited(Future<void>.microtask(onOverviewEntered));
    } else if (status == JStudiosV080SyncStatus.current ||
        status == JStudiosV080SyncStatus.localPending) {
      _scheduleDirty();
    }
  }

  void _tick() {
    if (_closed ||
        _revisionDrain.sealed ||
        _revisionDrain.paused ||
        !_active ||
        _busy ||
        _dialogOpen ||
        _debounce?.isActive == true) {
      return;
    }
    // No repeated SQL export or hashing in idle periods.
    if (shouldPollCloud(_lastFinished, DateTime.now())) {
      unawaited(synchronize());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasActive = _active;
    _active = state == AppLifecycleState.resumed;
    if (!_active) _debounce?.cancel();
    if (_active && !wasActive && !_busy && !_closed && !_dialogOpen) {
      unawaited(Future<void>.microtask(synchronize));
    }
  }

  /// Temporarily stop new sync work without clearing a session or state.
  /// The caller must release the lease if installation is not handed off.
  UpdatePauseLease? pauseForUpdate() {
    if (_closed || _dialogOpen || _revisionDrain.sealed) return null;
    final lease = _revisionDrain.tryPause(
      onRelease: () {
        if (!_closed && !_revisionDrain.sealed && _active) {
          unawaited(Future<void>.microtask(synchronize));
        }
      },
    );
    if (lease != null) _debounce?.cancel();
    return lease;
  }

  /// Seal every entry point, including manual conflict actions, and wait
  /// for an already dispatched legacy operation to finish. A conflict dialog
  /// must be closed before requesting migration. No unseal/fallback path.
  Future<bool> suspendForRevision() async {
    if (_closed || _dialogOpen) return false;
    _timer?.cancel();
    _debounce?.cancel();
    await _revisionDrain.seal();
    if (!_closed) notifyListeners();
    return revisionQuiescent;
  }

  Future<void> check() => _run(perform: false, manual: true);
  Future<void> synchronize() => _run(perform: true);
  Future<void> synchronizeManually() => _run(perform: true, manual: true);

  Future<void> _run({required bool perform, bool manual = false}) async {
    if (_busy ||
        _closed ||
        _dialogOpen ||
        (!manual && !_active) ||
        !_revisionDrain.tryBegin()) {
      return;
    }
    _debounce?.cancel();
    _background = !manual;
    if (perform) _dirty = false;
    _busy = true;
    _lastAttempt = DateTime.now();
    final elapsed = Stopwatch()..start();
    _phase('Lokalen Sync-Status laden …', elapsed);
    try {
      _lastSuccessful ??= await _service.lastSuccessfulSync();
      if (_closed) return;
      await _ensureMonitor();
      if (_closed) return;
      final value = await _service.run(
        perform: perform,
        allowDownload: canAutoImport?.call() ?? true,
        mayImport: () => !_closed && _active && (canAutoImport?.call() ?? true),
        onPhase: (phase) => _phase(phase, elapsed),
      );
      if (_closed) return;
      _result = value;
      _lastSuccessful = await _service.lastSuccessfulSync();
      if (value.message.contains('übernommen und verifiziert') ||
          value.message.contains('zusammengeführt und verifiziert')) {
        _revision++;
      }
      if (value.status == JStudiosV080SyncStatus.localPending) _dirty = true;
    } catch (error) {
      if (!_closed) {
        _result = JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.error,
          message: _service.describeError(error),
          failure: NativeSyncFailure.classify(error),
        );
      }
    } finally {
      if (perform && !_closed) {
        try {
          if (status == JStudiosV080SyncStatus.current) {
            onAnalyticsResult?.call(true);
          }
          if (status == JStudiosV080SyncStatus.error) {
            onAnalyticsResult?.call(false);
          }
        } catch (_) {}
      }
      developer.log(
        'Abgleich beendet (${elapsed.elapsedMilliseconds} ms)',
        name: 'JStudios.Sync',
      );
      _finish();
    }
  }

  // Hold off automatic sync throughout the preview/confirmation dialogue.
  Future<JStudiosV080SyncPreview?> conflictPreview() async {
    if (_busy || _closed || _dialogOpen || !_revisionDrain.tryBegin()) {
      throw StateError('Abgleich läuft bereits.');
    }
    _dialogOpen = true;
    _busy = true;
    _debounce?.cancel();
    notifyListeners();
    try {
      await _ensureMonitor();
      if (_closed) return null;
      return await _service.preview();
    } catch (error) {
      final message = _service.describeError(error);
      if (!_closed) {
        _result = JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.error,
          message: message,
          failure: NativeSyncFailure.classify(error),
        );
      }
      return null;
    } finally {
      _finish();
    }
  }

  void endConflictPreview() {
    if (_closed) return;
    _dialogOpen = false;
    if (status != JStudiosV080SyncStatus.conflict &&
        status != JStudiosV080SyncStatus.error) {
      _scheduleDirty();
    }
  }

  Future<void> resolve(
    JStudiosV080Resolution resolution, {
    required JStudiosV080SyncPreview preview,
  }) async {
    if (_busy || _closed || !_dialogOpen || !_revisionDrain.tryBegin()) return;
    _busy = true;
    _dirty = false;
    _lastAttempt = DateTime.now();
    final elapsed = Stopwatch()..start();
    _phase('Ausgewählte Konfliktlösung wird geprüft …', elapsed);
    try {
      final value = await _service.resolve(
        resolution,
        preview: preview,
        onPhase: (phase) => _phase(phase, elapsed),
      );
      if (_closed) return;
      _result = value;
      _lastSuccessful = await _service.lastSuccessfulSync();
      if (value.status == JStudiosV080SyncStatus.current) _revision++;
      if (value.status == JStudiosV080SyncStatus.localPending) _dirty = true;
    } catch (error) {
      if (!_closed) {
        _result = JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.error,
          message: _service.describeError(error),
          failure: NativeSyncFailure.classify(error),
        );
      }
    } finally {
      _finish();
    }
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_revisionDrain.seal());
    _debounce?.cancel();
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final subscription = _changes;
    if (subscription != null) unawaited(subscription.cancel());
    final monitor = _monitor;
    if (monitor != null) {
      unawaited(
        monitor.close().catchError((Object error) {
          developer.log(
            'SQLite-Freigabe fehlgeschlagen (${error.runtimeType})',
            name: 'JStudios.Sync',
          );
        }),
      );
    }
    _service.dispose();
    super.dispose();
  }
}
