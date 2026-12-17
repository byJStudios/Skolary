// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/sync/profile_document.dart';
import '../../core/platform/browser_transaction_lock.dart';

/// The old local profile stores are migration inputs, never destructively
/// rewritten by this journal. The single stored value is the new checkpoint.
/// A corrupt journal fails closed rather than importing a stale legacy photo.
final class ProfileJournalState {
  ProfileJournalState({
    required this.base,
    required this.draft,
    required this.cloudEstablished,
    this.conflictRemote,
  }) {
    if (base.account != draft.account ||
        (conflictRemote != null && conflictRemote!.account != base.account)) {
      throw const FormatException('Profile journal account mismatch');
    }
  }

  factory ProfileJournalState.migrate(ProfileDocument legacy) =>
      ProfileJournalState(base: legacy, draft: legacy, cloudEstablished: false);

  final ProfileDocument base;
  final ProfileDocument draft;
  final bool cloudEstablished;
  final ProfileDocument? conflictRemote;

  String encode() => jsonEncode({
    'schema': 1,
    'cloudEstablished': cloudEstablished,
    'base': jsonDecode(base.encode()),
    'draft': base.encode() == draft.encode()
        ? null
        : jsonDecode(draft.encode()),
    'conflict': conflictRemote == null
        ? null
        : jsonDecode(conflictRemote!.encode()),
  });

  static ProfileJournalState decode(String raw, String account) {
    if (raw.length > ProfileDocument.maxDocumentBytes * 3) {
      throw const FormatException('Profile journal too large');
    }
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        value.length != 5 ||
        value['schema'] != 1 ||
        value['cloudEstablished'] is! bool ||
        !value.containsKey('base') ||
        !value.containsKey('draft') ||
        !value.containsKey('conflict')) {
      throw const FormatException('Invalid profile journal');
    }
    final base = ProfileDocument.decode(jsonEncode(value['base']), account);
    return ProfileJournalState(
      base: base,
      draft: value['draft'] == null
          ? base
          : ProfileDocument.decode(jsonEncode(value['draft']), account),
      cloudEstablished: value['cloudEstablished'] as bool,
      conflictRemote: value['conflict'] == null
          ? null
          : ProfileDocument.decode(jsonEncode(value['conflict']), account),
    );
  }

  ProfileJournalState edit(ProfileDocument before, ProfileDocument after) =>
      ProfileJournalState(
        base: base,
        draft: draft.overlay(before: before, after: after),
        cloudEstablished: cloudEstablished,
        conflictRemote: conflictRemote,
      );

  /// Rebase edits made while a network operation was in flight. They remain
  /// pending until a subsequent conditional sync; confirmed cloud fields
  /// not explicitly edited in that interval are adopted.
  ProfileJournalState accept(ProfileJournalState sent, ProfileDocument remote) {
    final rebased = ProfileDocument.merge(
      base: sent.draft,
      local: draft,
      remote: remote,
    );
    if (rebased.conflicts.isNotEmpty) {
      // A receive may race a same-field editor change. Preserve both sides
      // rather than silently promoting the editor to a new cloud baseline.
      return ProfileJournalState(
        base: sent.draft,
        draft: draft,
        cloudEstablished: true,
        conflictRemote: remote,
      );
    }
    return ProfileJournalState(
      base: remote,
      draft: rebased.document,
      cloudEstablished: true,
    );
  }

  ProfileJournalState withConflict(ProfileDocument remote) =>
      ProfileJournalState(
        base: base,
        draft: draft,
        cloudEstablished: cloudEstablished,
        conflictRemote: remote,
      );

  Set<ProfileField> get conflicts => conflictRemote == null
      ? const {}
      : ProfileDocument.merge(
          base: base,
          local: draft,
          remote: conflictRemote!,
        ).conflicts;

  /// Resolve only conflicting fields; preserve all nonconflicting edits.
  /// A later cloud revision is checked again by the normal CAS merge.
  ProfileJournalState resolve(Set<ProfileField> keepLocal) {
    final remote = conflictRemote;
    if (remote == null) throw StateError('No profile conflict');
    final merged = ProfileDocument.merge(
      base: base,
      local: draft,
      remote: remote,
    );
    if (!merged.conflicts.containsAll(keepLocal)) {
      throw ArgumentError('Unknown conflict field');
    }
    return ProfileJournalState(
      base: remote,
      draft: merged.document.overlay(
        before: remote,
        after: draft,
        fields: keepLocal,
      ),
      cloudEstablished: true,
    );
  }
}

/// One account-scoped atomic value, using the existing platform preferences.
/// Local read/modify/write and remote reconciliation use distinct leases.
/// Browser Web Locks protect all same-origin documents; native sessions
/// share an in-process queue. No timeout-based lock stealing.
final class ProfileSyncJournal {
  ProfileSyncJournal({SharedPreferencesAsync? preferences})
    : _prefs = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;
  static final _tails = <String, Future<void>>{};

  Future<T> _serial<T>(String name, Future<T> Function() work) async {
    final previous = _tails[name];
    final done = Completer<void>();
    _tails[name] = done.future;
    try {
      if (previous != null) await previous;
      return await withBrowserTransactionLock(name, work);
    } finally {
      if (identical(_tails[name], done.future)) _tails.remove(name);
      done.complete();
    }
  }

  Future<T> transaction<T>(String account, Future<T> Function() work) =>
      _serial('profile-local:${_key(account)}', work);

  Future<T> syncTransaction<T>(String account, Future<T> Function() work) =>
      _serial('profile-cloud:${_key(account)}', work);

  void Function() watch(String account, void Function() changed) =>
      watchBrowserStorageRecord(_key(account), changed);

  String _key(String account) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(account)) {
      throw ArgumentError('Invalid profile account');
    }
    return 'jstudios.profile.sync.v1.$account';
  }

  Future<ProfileJournalState?> load(String account) async {
    final raw = await _prefs.getString(_key(account));
    return raw == null ? null : ProfileJournalState.decode(raw, account);
  }

  Future<void> save(ProfileJournalState state) =>
      _prefs.setString(_key(state.base.account), state.encode());
}
