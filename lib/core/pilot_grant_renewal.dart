/// Scheduling only. This class never validates a signature, issues a grant or
/// makes an authorization decision. Pass timestamps from a verified grant.
class PilotGrantRenewalPolicy {
  const PilotGrantRenewalPolicy._();

  static const maximumRefreshInterval = Duration(hours: 24);

  /// Refresh at half the signed lifetime, or after 24 hours, whichever is
  /// earlier. Short legacy grants retain their original expiry.
  static bool due({
    required int issued,
    required int expires,
    required DateTime now,
  }) {
    final current = now.toUtc().millisecondsSinceEpoch;
    final lifetime = expires - issued;
    if (issued < 0 || lifetime <= 0 || current < issued || current >= expires) {
      return true;
    }
    final half = lifetime ~/ 2;
    final interval = half < maximumRefreshInterval.inMilliseconds
        ? half
        : maximumRefreshInterval.inMilliseconds;
    return current - issued >= interval;
  }
}
