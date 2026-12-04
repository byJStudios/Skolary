import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/microsoft_user.dart';
import '../../domain/signature_cloud_protocol.dart';
import 'signature_cloud_sync.dart';
import 'signature_vault.dart';
import '../../core/updates/update_pause_lease.dart';
import '../../data/sync/sync_drain_gate.dart';

typedef OpenSignatureCloud = Future<SignatureCloudTransport> Function(
  bool interactive,
  bool Function() active,
);

class SignatureSyncController extends ChangeNotifier {
  SignatureSyncController({
    required this.vault,
    required this.openCloud,
    required this.sessionActive,
  });
  final JStudiosSignatureVault vault;
  final OpenSignatureCloud openCloud;
  final bool Function() sessionActive;
  SignatureSyncStatus status = SignatureSyncStatus.locked;
  SignatureSyncConflict? conflict;
  int revision = 0, localGeneration = 0;
  bool _disposed = false, _busy = false, _pending = false;
  bool _restoring = false, _restoreDeferred = false;
  final _updateDrain = SyncDrainGate();

  /// Preserve the live legacy vault session and wait for an admitted operation.
  /// An initial password restore can lead to connect, so defer until it ends.
  UpdatePauseLease? pauseForUpdate() {
    if (_disposed || !sessionActive() || _restoring) return null;
    final lease = _updateDrain.tryPause(
      onRelease: () {
        if (_disposed || !sessionActive()) return;
        if (_restoreDeferred) {
          _restoreDeferred = false;
          unawaited(restore());
        } else if (unlocked) {
          requestSync();
        }
      },
    );
    if (lease != null) _debounce?.cancel();
    return lease;
  }

  bool get busy => _busy;
  bool get unlocked => _engine != null && _password != null;
  String? _password;
  SignatureCloudSync? _engine;
  Timer? _poll, _debounce;
  int _epoch = 0;
  bool _active(int epoch) => !_disposed && sessionActive() && epoch == _epoch;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> restore() async {
    if (_disposed || !sessionActive() || _restoring) return;
    if (_updateDrain.paused) {
      _restoreDeferred = true;
      return;
    }
    _restoring = true;
    try {
      final password = await vault.rememberedPassword();
      if (password != null &&
          !_disposed &&
          sessionActive() &&
          !unlocked &&
          !_busy) {
        await connect(
          password,
          remember: true,
          interactive: false,
          allowCreate: false,
        );
      }
    } catch (_) {
      if (!_disposed) {
        status = SignatureSyncStatus.failed;
        _changed();
      }
    } finally {
      _restoring = false;
    }
  }

  Future<void> connect(
    String password, {
    required bool remember,
    required bool interactive,
    required bool allowCreate,
  }) async {
    if (_busy ||
        _disposed ||
        !sessionActive() ||
        password.runes.length < 12 ||
        !_updateDrain.tryBegin()) {
      return;
    }
    _closeSession();
    final epoch = _epoch;
    bool active() => _active(epoch);
    _busy = true;
    status = SignatureSyncStatus.syncing;
    _changed();
    try {
      final cloud = await openCloud(interactive, active);
      if (!active()) {
        cloud.close();
        return;
      }
      _engine = SignatureCloudSync(
        vault: vault,
        transport: cloud,
        active: active,
      );
      _password = password;
      final result = await _engine!.synchronize(
        password,
        allowCreate: allowCreate,
      );
      if (!active()) return;
      _apply(result);
      if (remember) {
        await vault.rememberPassword(password);
      } else {
        await vault.forgetPassword();
      }
      if (!active()) return;
      _poll = Timer.periodic(const Duration(seconds: 30), (_) {
        if (conflict == null) unawaited(syncNow());
      });
    } catch (_) {
      if (active()) {
        _closeSession();
        status = SignatureSyncStatus.failed;
      }
    } finally {
      _updateDrain.finish();
      if (!_disposed && (epoch == _epoch || !unlocked)) {
        _busy = false;
        _changed();
      }
    }
  }

  void _apply(SignatureSyncResult result) {
    revision = result.revision;
    conflict = result.conflict;
    status = conflict == null
        ? SignatureSyncStatus.ready
        : SignatureSyncStatus.conflict;
    if (result.localChanged) localGeneration++;
  }

  Future<void> syncNow() async {
    if (!unlocked || _disposed || !sessionActive()) return;
    if (_busy || _updateDrain.paused) {
      _pending = true;
      return;
    }
    if (!_updateDrain.tryBegin()) return;
    final epoch = _epoch;
    _busy = true;
    status = SignatureSyncStatus.syncing;
    _changed();
    try {
      final result = await _engine!.synchronize(_password!, allowCreate: false);
      if (_active(epoch)) _apply(result);
    } catch (_) {
      if (_active(epoch)) {
        status = SignatureSyncStatus.failed;
        conflict = null;
      }
    } finally {
      _updateDrain.finish();
      if (_active(epoch)) {
        _busy = false;
        _changed();
        if (_pending) {
          _pending = false;
          requestSync();
        }
      }
    }
  }

  void requestSync() {
    if (!unlocked || _disposed) return;
    if (_updateDrain.paused) {
      _pending = true;
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => unawaited(syncNow()));
  }

  Future<void> resolve(
    SignatureSyncConflict reviewed, {
    required bool useCloud,
  }) async {
    if (_busy ||
        !unlocked ||
        !identical(conflict, reviewed) ||
        _disposed ||
        !sessionActive() ||
        !_updateDrain.tryBegin()) {
      return;
    }
    final epoch = _epoch;
    _busy = true;
    status = SignatureSyncStatus.syncing;
    _changed();
    try {
      final result = await _engine!.resolve(
        reviewed,
        _password!,
        useCloud: useCloud,
      );
      if (_active(epoch)) _apply(result);
    } catch (_) {
      if (_active(epoch)) {
        status = SignatureSyncStatus.failed;
        conflict = null;
      }
    } finally {
      _updateDrain.finish();
      if (_active(epoch)) {
        _busy = false;
        _changed();
        if (_pending) {
          _pending = false;
          requestSync();
        }
      }
    }
  }

  Future<void> disconnect() async {
    if (_busy || _disposed || !sessionActive() || !_updateDrain.tryBegin()) {
      return;
    }
    _closeSession();
    status = SignatureSyncStatus.locked;
    _busy = true;
    _changed();
    try {
      await vault.forgetPassword();
    } catch (_) {
      status = SignatureSyncStatus.failed;
    } finally {
      _updateDrain.finish();
      _busy = false;
      _changed();
    }
  }

  void _closeSession() {
    _epoch++;
    _poll?.cancel();
    _poll = null;
    _debounce?.cancel();
    _debounce = null;
    _pending = false;
    _engine?.close();
    _engine = null;
    _password = null;
    conflict = null;
    revision = 0;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_updateDrain.seal());
    _closeSession();
    super.dispose();
  }
}

class SignatureSyncScope extends InheritedNotifier<SignatureSyncController> {
  const SignatureSyncScope({
    super.key,
    required SignatureSyncController controller,
    required super.child,
  }) : super(notifier: controller);
  static SignatureSyncController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SignatureSyncScope>()
      ?.notifier;
}

class SignatureSyncHost extends StatefulWidget {
  const SignatureSyncHost({
    super.key,
    required this.user,
    required this.openCloud,
    required this.sessionActive,
    required this.child,
  });
  final MicrosoftUser user;
  final OpenSignatureCloud openCloud;
  final bool Function() sessionActive;
  final Widget child;
  @override
  State<SignatureSyncHost> createState() => _SignatureSyncHostState();
}

class _SignatureSyncHostState extends State<SignatureSyncHost> {
  late final SignatureSyncController _controller = SignatureSyncController(
    vault: JStudiosSignatureVault.forUser(widget.user),
    openCloud: (interactive, active) => widget.openCloud(interactive, active),
    sessionActive: () => mounted && widget.sessionActive(),
  );
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_controller.restore());
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SignatureSyncScope(controller: _controller, child: widget.child);
}
