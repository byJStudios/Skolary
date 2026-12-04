// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';

import 'update_pause_lease.dart';

class UpdatePreparationInProgress implements Exception {
  const UpdatePreparationInProgress();
}

/// Counts complete asynchronous local operations, not just individual writes.
/// An already-started operation may finish its own nested work. A separate
/// new operation cannot start during the reservation.
class UpdateActivityGate {
  UpdateActivityGate([this._onIdle]);
  final void Function()? _onIdle;
  int _running = 0;
  _ActivityPause? _pause;
  Completer<void>? _drained;
  bool get idle => _running == 0;
  bool get paused => _pause != null;

  Future<T> run<T>(Future<T> Function() work) {
    final parent = Zone.current[this];
    final nested = parent is _ActivityTicket && parent.operations > 0;
    if (paused && !nested) {
      return Future<T>.error(const UpdatePreparationInProgress());
    }
    final ticket = nested ? parent : _ActivityTicket();
    ticket.operations++;
    _running++;
    return runZoned(() async {
      try {
        return await work();
      } catch (_) {
        _pause?.failed = true;
        rethrow;
      } finally {
        ticket.operations--;
        _running--;
        if (idle) {
          _drained?.complete();
          _drained = null;
          if (!paused) _onIdle?.call();
        }
      }
    }, zoneValues: {this: ticket});
  }

  UpdatePauseLease? tryPause() {
    if (paused) return null;
    final lease = _ActivityPause(
      this,
      idle ? Future<void>.value() : (_drained ??= Completer<void>()).future,
    );
    _pause = lease;
    return lease;
  }
}

class _ActivityTicket {
  int operations = 0;
}

class _ActivityPause implements UpdatePauseLease {
  _ActivityPause(this.gate, this.drained);
  final UpdateActivityGate gate;
  bool failed = false;
  @override
  final Future<void> drained;
  @override
  bool get active => identical(gate._pause, this);
  @override
  bool get quiescent => active && gate.idle && !failed;
  @override
  void release() {
    if (!active) return;
    gate._pause = null;
    if (gate.idle) gate._onIdle?.call();
  }
}

/// One registry per storage subsystem. Scope entries disappear after the last
/// operation and reservation; unrelated accounts never share a pause.
class ScopedUpdateActivity {
  final _gates = <String, UpdateActivityGate>{};

  UpdateActivityGate _gate(String scope) => _gates.putIfAbsent(scope, () {
    late final UpdateActivityGate gate;
    gate = UpdateActivityGate(() {
      if (identical(_gates[scope], gate) && gate.idle && !gate.paused) {
        _gates.remove(scope);
      }
    });
    return gate;
  });

  Future<T> run<T>(String scope, Future<T> Function() work) =>
      _gate(scope).run(work);
  UpdatePauseLease? tryPause(String scope) => _gate(scope).tryPause();
}
