// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

/// A temporary reservation of an update participant. It must not revoke
/// credentials, discard pending edits, or undo a permanent migration seal.
abstract interface class UpdatePauseLease {
  bool get active;
  bool get quiescent;
  Future<void> get drained;
  void release();
}

/// Reserve all participants synchronously before waiting. A partial failure
/// releases only reservations acquired by this attempt, in reverse order.
class UpdatePauseGroup implements UpdatePauseLease {
  UpdatePauseGroup._(this._leases);
  final List<UpdatePauseLease> _leases;
  bool _released = false;

  static UpdatePauseGroup? tryAcquire(
    Iterable<UpdatePauseLease? Function()> participants, {
    bool allowEmpty = false,
  }) {
    final leases = <UpdatePauseLease>[];
    try {
      for (final reserve in participants) {
        final lease = reserve();
        if (lease == null) {
          for (final acquired in leases.reversed) {
            acquired.release();
          }
          return null;
        }
        leases.add(lease);
      }
      if (leases.isEmpty && !allowEmpty) return null;
      return UpdatePauseGroup._(List.unmodifiable(leases));
    } catch (_) {
      for (final lease in leases.reversed) {
        lease.release();
      }
      rethrow;
    }
  }

  @override
  bool get active => !_released && _leases.every((lease) => lease.active);
  @override
  bool get quiescent => active && _leases.every((lease) => lease.quiescent);
  @override
  Future<void> get drained =>
      Future.wait<void>(_leases.map((lease) => lease.drained));

  /// A timeout is a failed preparation, never permission to install.
  /// Already dispatched operations are allowed to finish normally.
  Future<bool> waitUntilReady({
    required bool Function() stillSafe,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!active) {
      release();
      return false;
    }
    try {
      await drained.timeout(timeout);
      if (quiescent && stillSafe()) return true;
    } catch (_) {
      // Fail closed; do not cancel a committed or in-flight data operation.
    }
    release();
    return false;
  }

  @override
  void release() {
    if (_released) return;
    _released = true;
    for (final lease in _leases.reversed) {
      lease.release();
    }
  }
}
