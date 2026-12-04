import 'dart:async';

/// A browser document owns exactly one workspace. After leaving it, never
/// reuse its in-memory identity, even when MSAL cleanup fails.
Future<void> finishPrivateBrowserExit({
  required Future<void> Function() clearSession,
  required void Function() restartDocument,
  Duration cleanupTimeout = const Duration(seconds: 5),
  Future<void> Function()? preventRestore,
}) async {
  // With a persistent OAuth cache, a failed clear must never reopen the
  // previous workspace. Establish the durable exit guard before restarting.
  await preventRestore?.call();
  try {
    await clearSession().timeout(cleanupTimeout);
  } catch (_) {
    // The local workspace has already been hidden. A fresh document is
    // mandatory even if the old authentication bridge cannot clear itself.
  }
  restartDocument();
}
