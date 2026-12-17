// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import '../../domain/sync/profile_document.dart';

/// Transport must enforce an account-bound active lease and conditional
/// create/replace against the exact observed version. Never unconditional PUT.
typedef ProfileRemote = ({String version, String raw});

abstract interface class ProfileTransport {
  Future<ProfileRemote?> read();
  Future<ProfileRemote> commit(ProfileRemote? expected, String raw);
  void close();
}

final class ProfileConflict implements Exception {
  const ProfileConflict();
}

enum ProfileSyncStatus { synchronized, conflict, remoteMissing }

final class ProfileSyncResult {
  const ProfileSyncResult(
    this.status, {
    this.document,
    this.conflicts = const {},
  });
  final ProfileSyncStatus status;
  final ProfileDocument? document;
  final Set<ProfileField> conflicts;
}

/// Stateless reconciliation engine. A caller must persist the base and draft
/// before calling, serialize local edits, and only advance its checkpoint
/// after a confirmed result. A failed/uncertain commit leaves both intact.
final class ProfileSyncService {
  ProfileSyncService(this.transport, {required this.active});

  final ProfileTransport transport;
  final bool Function() active;

  void _requireActive() {
    if (!active()) throw StateError('Profile session closed');
  }

  Future<ProfileSyncResult> synchronize({
    required ProfileDocument local,
    required ProfileDocument? base,
    required bool initialMigration,
    ProfileDocument? migrationBaseline,
  }) async {
    if ((base != null && base.account != local.account) ||
        (migrationBaseline != null &&
            migrationBaseline.account != local.account)) {
      throw const FormatException('Profile account mismatch');
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      _requireActive();
      final observed = await transport.read();
      _requireActive();
      if (observed == null && (base != null || !initialMigration)) {
        // A missing formerly observed file may have been deliberately
        // removed. Never recreate it from stale local state automatically.
        return const ProfileSyncResult(ProfileSyncStatus.remoteMissing);
      }
      final remote = observed == null
          ? null
          : ProfileDocument.decode(observed.raw, local.account);
      final ProfileDocument desired;
      if (remote == null) {
        desired = local;
      } else if (base == null && migrationBaseline == null) {
        // Legacy imports alone cannot override an existing cloud profile.
        return ProfileSyncResult(
          ProfileSyncStatus.synchronized,
          document: remote,
        );
      } else {
        final merged = ProfileDocument.merge(
          base: base ?? migrationBaseline!,
          local: local,
          remote: remote,
        );
        if (merged.conflicts.isNotEmpty) {
          return ProfileSyncResult(
            ProfileSyncStatus.conflict,
            document: remote,
            conflicts: merged.conflicts,
          );
        }
        desired = merged.document;
      }
      if (remote != null && desired.encode() == remote.encode()) {
        return ProfileSyncResult(
          ProfileSyncStatus.synchronized,
          document: remote,
        );
      }
      try {
        _requireActive();
        final committed = await transport.commit(observed, desired.encode());
        _requireActive();
        if (committed.version.isEmpty || committed.raw != desired.encode()) {
          throw StateError('Profile write not confirmed');
        }
        return ProfileSyncResult(
          ProfileSyncStatus.synchronized,
          document: desired,
        );
      } on ProfileConflict {
        if (attempt == 2) rethrow;
      }
    }
    throw StateError('Profile reconciliation exhausted');
  }
}
