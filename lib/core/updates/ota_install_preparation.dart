// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'update_pause_lease.dart';

typedef OtaWorkspacePreparation = Future<OtaPreparedWorkspace?> Function(
  bool Function() stillSafe,
  Future<bool> Function() verifyArtifact,
);

/// Holds drained sync and storage reservations until the caller releases them.
/// This is preparation only: it neither grants installation permission nor
/// starts an installer. The caller must keep its workspace/editor lock held.
class OtaPreparedWorkspace implements UpdatePauseLease {
  OtaPreparedWorkspace._(this._sync, this._storage);
  final UpdatePauseGroup _sync;
  final UpdatePauseGroup _storage;
  bool _released = false;

  @override
  bool get active => !_released && _sync.active && _storage.active;
  @override
  bool get quiescent => active && _sync.quiescent && _storage.quiescent;
  @override
  Future<void> get drained => Future.wait([_sync.drained, _storage.drained]);

  @override
  void release() {
    if (_released) return;
    _released = true;
    try {
      _storage.release();
    } finally {
      _sync.release();
    }
  }
}

/// Let admitted sync work finish its local writes BEFORE reserving storage.
/// Use one deadline for all phases, including the final artifact recheck.
Future<OtaPreparedWorkspace?> prepareOtaWorkspace({
  required Iterable<UpdatePauseLease? Function()> syncParticipants,
  required Iterable<UpdatePauseLease? Function()> storageParticipants,
  required bool Function() stillSafe,
  required Future<bool> Function() verifyArtifact,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final watch = Stopwatch()..start();
  Duration remaining() => timeout - watch.elapsed;
  UpdatePauseGroup? sync;
  UpdatePauseGroup? storage;
  var transferred = false;
  try {
    if (remaining() <= Duration.zero || !stillSafe()) return null;
    sync = UpdatePauseGroup.tryAcquire(syncParticipants);
    if (sync == null ||
        !await sync.waitUntilReady(
          stillSafe: stillSafe,
          timeout: remaining(),
        )) {
      return null;
    }
    if (!sync.quiescent || !stillSafe() || remaining() <= Duration.zero) {
      return null;
    }
    storage = UpdatePauseGroup.tryAcquire(storageParticipants);
    if (storage == null ||
        !await storage.waitUntilReady(
          stillSafe: () => sync!.quiescent && stillSafe(),
          timeout: remaining(),
        )) {
      return null;
    }
    if (!sync.quiescent ||
        !storage.quiescent ||
        !stillSafe() ||
        remaining() <= Duration.zero) {
      return null;
    }
    // Read-only validation; a timed-out verifier must never launch anything.
    final verified = await verifyArtifact().timeout(remaining());
    if (!verified ||
        !sync.quiescent ||
        !storage.quiescent ||
        !stillSafe() ||
        remaining() <= Duration.zero) {
      return null;
    }
    final prepared = OtaPreparedWorkspace._(sync, storage);
    transferred = true;
    return prepared;
  } catch (_) {
    return null;
  } finally {
    if (!transferred) {
      try {
        storage?.release();
      } finally {
        sync?.release();
      }
    }
  }
}
