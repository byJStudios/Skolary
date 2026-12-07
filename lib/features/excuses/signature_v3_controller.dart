import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/microsoft_user.dart';
import '../../core/app_version.dart';
import 'signature_v3_store.dart';
import 'signature_v3_sync.dart';
import '../../data/sync/sync_drain_gate.dart';
import '../../core/updates/update_pause_lease.dart';

enum SignatureV3Status { syncing, ready, offline, conflict }

typedef OpenSignatureV3Cloud = Future<SignatureV3Transport> Function(
  bool Function() active,
);

class SignatureV3Controller extends ChangeNotifier {
  SignatureV3Controller({
    required this.store,
    required this.openCloud,
    required this.sessionActive,
    this.pollInterval = const Duration(seconds: 60),
    this.debounce = const Duration(seconds: 2),
  });
  final SignatureV3Store store;
  final OpenSignatureV3Cloud openCloud;
  final bool Function() sessionActive;
  final Duration pollInterval, debounce;
  SignatureV3Status status = SignatureV3Status.syncing;
  SignatureV3Review? review;
  int localGeneration = 0;
  int _localEdits = 0;
  final _updateDrain = SyncDrainGate();
  bool _disposed = false, _busy = false, _pending = false;
  bool get busy => _busy;
  SignatureV3Sync? _engine;
  Timer? _poll, _scheduled;

  bool get _active => !_disposed && sessionActive();
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void start() {
    if (!_active || _poll != null) return;
    _poll = Timer.periodic(pollInterval, (_) {
      if (review == null) unawaited(syncNow());
    });
    unawaited(syncNow());
  }

  void requestSync() {
    if (!_active) return;
    if (_updateDrain.paused) {
      _pending = true;
      return;
    }
    _scheduled?.cancel();
    _scheduled = Timer(debounce, () => unawaited(syncNow()));
  }

  /// A committed local template edit is visible immediately, even offline.
  void localTemplatesChanged() {
    if (!_active) return;
    _localEdits++;
    localGeneration++;
    review = null;
    status = SignatureV3Status.syncing;
    _notify();
    requestSync();
  }

  /// Do not revoke an active signature transport during update preparation:
  /// the existing CAS/journal operation must finish normally.
  UpdatePauseLease? pauseForUpdate() {
    if (!_active) return null;
    final lease = _updateDrain.tryPause(
      onRelease: () {
        if (_active) {
          _pending = false;
          requestSync();
        }
      },
    );
    if (lease != null) _scheduled?.cancel();
    return lease;
  }

  Future<void> syncNow() => _run();
  Future<void> resolve(
    SignatureV3Review selected, {
    required bool useCloud,
  }) async {
    if (!identical(review, selected) || _busy) return;
    await _run(selected: selected, useCloud: useCloud);
  }

  Future<void> _run({
    SignatureV3Review? selected,
    bool useCloud = false,
  }) async {
    if (!_active) return;
    if (_busy || _updateDrain.paused) {
      _pending = true;
      return;
    }
    if (!_updateDrain.tryBegin()) return;
    _busy = true;
    final startingEdits = _localEdits;
    status = SignatureV3Status.syncing;
    _notify();
    try {
      if (_engine == null) {
        final transport = await openCloud(() => _active);
        if (!_active) {
          transport.close();
          return;
        }
        _engine = SignatureV3Sync(
          store: store,
          transport: transport,
          active: () => _active,
        );
      }
      final result = selected == null
          ? await _engine!.synchronize()
          : await _engine!.resolve(selected, useCloud: useCloud);
      if (!_active) return;
      final editedDuringSync = startingEdits != _localEdits;
      review = editedDuringSync ? null : result.review;
      final followUp = editedDuringSync || result.needsUpload;
      status = review != null
          ? SignatureV3Status.conflict
          : followUp
          ? SignatureV3Status.syncing
          : SignatureV3Status.ready;
      if (result.localChanged) localGeneration++;
      if (followUp) _pending = true;
    } catch (_) {
      if (_active) {
        _engine?.close();
        _engine = null;
        review = null;
        status = SignatureV3Status.offline;
      }
    } finally {
      _busy = false;
      _updateDrain.finish();
      if (_active) {
        _notify();
        if (_pending && !_updateDrain.paused) {
          _pending = false;
          requestSync();
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_updateDrain.seal());
    _poll?.cancel();
    _scheduled?.cancel();
    _engine?.close();
    _engine = null;
    review = null;
    super.dispose();
  }
}

class SignatureV3Scope extends InheritedNotifier<SignatureV3Controller> {
  const SignatureV3Scope({
    super.key,
    required SignatureV3Controller controller,
    required super.child,
  }) : super(notifier: controller);
  static SignatureV3Controller? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SignatureV3Scope>()?.notifier;
}

class SignatureV3Host extends StatefulWidget {
  const SignatureV3Host({
    super.key,
    required this.user,
    required this.openCloud,
    required this.sessionActive,
    required this.child,
  });
  final MicrosoftUser user;
  final OpenSignatureV3Cloud openCloud;
  final bool Function() sessionActive;
  final Widget child;
  @override
  State<SignatureV3Host> createState() => _SignatureV3HostState();
}

class _SignatureV3HostState extends State<SignatureV3Host>
    with WidgetsBindingObserver {
  late final _store = JStudiosSignatureV3Store.forUser(widget.user);
  void Function()? _unwatch;
  late final _controller = SignatureV3Controller(
    store: _store,
    openCloud: (active) => widget.openCloud(active),
    sessionActive: () => mounted && widget.sessionActive(),
  );
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (JStudiosAppVersion.parallelSignaturePortalPreview) {
      _unwatch = _store.watchExternalChanges(_controller.localTemplatesChanged);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.start();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _controller.requestSync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unwatch?.call();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SignatureV3Scope(controller: _controller, child: widget.child);
}
