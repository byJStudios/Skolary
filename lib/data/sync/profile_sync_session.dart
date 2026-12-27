// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/microsoft_user.dart';
import '../../core/updates/profile_update_activity.dart';
import '../../domain/sync/profile_document.dart';
import '../storage/profile_sync_journal.dart';
import 'profile_sync_service.dart';

/// Local-first profile session. One per admitted workspace. Network operations
/// never block the local edit queue. Every local change is persisted before
/// the UI acknowledges it; a failed cloud operation keeps the journal intact.
final class ProfileSyncSession extends ChangeNotifier
    with WidgetsBindingObserver {
  ProfileSyncSession._(
    this._state, {
    required this.user,
    required this.journal,
    required this.workspaceActive,
    required this.cloudAllowed,
    required this.openTransport,
  });

  static Future<ProfileSyncSession> open({
    required MicrosoftUser user,
    ProfileDocument? legacy,
    ProfileDocument Function()? legacyFactory,
    required bool Function() workspaceActive,
    required bool Function() cloudAllowed,
    required Future<ProfileTransport> Function(bool Function() active)
    openTransport,
    ProfileSyncJournal? journal,
  }) async {
    final store = journal ?? ProfileSyncJournal();
    final account = ProfileDocument.accountFor(user);
    if ((legacy == null) == (legacyFactory == null) || !workspaceActive()) {
      throw StateError('Profile workspace unavailable');
    }
    final state = await ProfileUpdateActivity.run(
      user,
      () => store.transaction(account, () async {
        final existing = await store.load(account);
        if (!workspaceActive()) throw StateError('Profile workspace closed');
        if (existing != null) return existing;
        final initial = legacy ?? legacyFactory!();
        if (initial.account != account) {
          throw StateError('Foreign legacy profile');
        }
        final migrated = ProfileJournalState.migrate(initial);
        await store.save(migrated);
        return migrated;
      }),
    );

    if (!workspaceActive()) throw StateError('Profile workspace closed');
    return ProfileSyncSession._(
      state,
      user: user,
      journal: store,
      workspaceActive: workspaceActive,
      cloudAllowed: cloudAllowed,
      openTransport: openTransport,
    );
  }

  final MicrosoftUser user;
  final ProfileSyncJournal journal;
  final bool Function() workspaceActive;
  final bool Function() cloudAllowed;
  final Future<ProfileTransport> Function(bool Function() active) openTransport;
  Future<void> Function(ProfileTransport, bool Function())? syncDashboard;
  ProfileJournalState _state;
  ProfileJournalState get state => _state;
  bool _closed = false;
  bool _foreground = true;
  bool _started = false;
  bool _pending = false;
  bool _remoteMissing = false;
  bool get remoteMissing => _remoteMissing;
  bool get pending =>
      _pending ||
      !_state.cloudEstablished ||
      _state.base.encode() != _state.draft.encode();
  bool get syncing => _flight != null;
  bool get active => !_closed && workspaceActive();
  String get _account => ProfileDocument.accountFor(user);
  void Function()? _unwatch;
  Future<void>? _flight;
  Timer? _timer;
  ProfileTransport? _transport;

  Future<T> _mutate<T>(Future<T> Function() work) =>
      ProfileUpdateActivity.run(user, () async {
        return journal.transaction(_account, () async {
          if (!active) throw StateError('Profile workspace closed');
          final current = await journal.load(_account);
          if (!active || current == null) {
            throw StateError('Profile journal unavailable');
          }
          final changed = _state.encode() != current.encode();
          _state = current;
          if (changed) notifyListeners();
          return work();
        });
      });

  Future<void> _persist(ProfileJournalState next) async {
    if (!active) throw StateError('Profile workspace closed');
    await journal.save(next);
    if (!active) return; // Old account journal is safe; never update new UI.
    _state = next;
    notifyListeners();
  }

  Future<void> edit(ProfileDocument before, ProfileDocument after) async {
    await _mutate(() {
      for (final field in ProfileField.values) {
        final old = before.value(field), edited = after.value(field);
        final current = _state.draft.value(field);
        if (old != edited && current != old && current != edited) {
          throw StateError('Profile changed while editor was open');
        }
      }
      return _persist(_state.edit(before, after));
    });
    if (_started) unawaited(synchronize());
  }

  Future<void> resolve(Set<ProfileField> keepLocal, {String? expected}) async {
    final observed = expected ?? _state.encode();
    await _mutate(() {
      if (_state.encode() != observed) {
        throw StateError('Profile conflict changed');
      }
      return _persist(_state.resolve(keepLocal));
    });
    if (_started) unawaited(synchronize());
  }

  void start() {
    if (_started || !active) return;
    _started = true;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground =
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    WidgetsBinding.instance.addObserver(this);
    _unwatch = journal.watch(_account, () => unawaited(_refresh()));

    _timer = Timer.periodic(const Duration(seconds: 75), (_) {
      if (_foreground) unawaited(_refreshAndSync());
    });
    unawaited(synchronize());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasForeground = _foreground;
    _foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_foreground && !wasForeground) unawaited(_refreshAndSync());
  }

  Future<void> _refresh() async {
    if (!active) return;
    try {
      await _mutate(() async {});
    } catch (_) {
      _pending = true;
      if (active) notifyListeners();
    }
  }

  Future<void> _refreshAndSync() async {
    await _refresh();
    await synchronize();
  }

  /// Duplicate requests join; errors are represented as pending, not logged
  /// with profile fields or authentication data. OTA sees the entire activity.
  Future<void> synchronize() {
    if (!active || !_foreground || !cloudAllowed()) return Future.value();
    final existing = _flight;
    if (existing != null) return existing;
    final flight = _run();
    _flight = flight;
    return flight;
  }

  Future<void> _run() async {
    try {
      await ProfileUpdateActivity.run(
        user,
        () => journal.syncTransaction(_account, () async {
          bool admitted() => active && cloudAllowed();
          if (!admitted()) return;
          final sent = await _mutate(() async => _state);
          if (!admitted()) return;
          final transport = await openTransport(admitted);
          _transport = transport;
          try {
            if (!admitted()) return;
            final result = await ProfileSyncService(transport, active: admitted)
                .synchronize(
                  local: sent.draft,
                  base: sent.cloudEstablished ? sent.base : null,
                  initialMigration:
                      !sent.cloudEstablished && sent.conflictRemote == null,
                  migrationBaseline: sent.cloudEstablished ? null : sent.base,
                );
            if (!admitted()) return;
            await _mutate(() async {
              // A conflict resolution may have advanced the baseline while
              // this request was running. Never replace that newer checkpoint.
              if (_state.base.encode() != sent.base.encode() ||
                  _state.cloudEstablished != sent.cloudEstablished) {
                return;
              }
              _remoteMissing = result.status == ProfileSyncStatus.remoteMissing;
              if (result.status == ProfileSyncStatus.synchronized) {
                await _persist(_state.accept(sent, result.document!));
                _pending = false;
              } else if (result.status == ProfileSyncStatus.conflict) {
                await _persist(_state.withConflict(result.document!));
              } else {
                _pending = true;
              }
            });
            if (admitted() && !_remoteMissing) {
              await syncDashboard?.call(transport, admitted);
            }
          } finally {
            transport.close();
            if (identical(_transport, transport)) _transport = null;
          }
        }),
      );
    } catch (_) {
      // Offline, revoked, quota, uncertain commit or update pause: keep
      // the last durable state and retry after the session is available.
      _pending = true;
    } finally {
      _flight = null;
      if (active) notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _unwatch?.call();
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _transport?.close();
    super.dispose();
  }
}
