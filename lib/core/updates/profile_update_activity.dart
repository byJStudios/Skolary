// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import '../microsoft_user.dart';
import 'update_activity_gate.dart';
import 'update_pause_lease.dart';

/// Profile fields and the local avatar share one account-bound reservation.
/// An admitted edit can finish both stores while new edits are deferred.
class ProfileUpdateActivity {
  ProfileUpdateActivity._();
  static final _activity = ScopedUpdateActivity();

  static String _scope(MicrosoftUser user) =>
      '${user.tenantId.length}:${user.tenantId}${user.id}';

  static Future<T> run<T>(MicrosoftUser user, Future<T> Function() work) =>
      _activity.run(_scope(user), work);

  static UpdatePauseLease? pauseForUpdate(MicrosoftUser user) =>
      _activity.tryPause(_scope(user));
}
