/// Navigation swipe policy. Direction is relative to the module order.
/// Short flicks qualify, incidental taps and small drags do not.
class JStudiosV075SwipePolicy {
  const JStudiosV075SwipePolicy._();

  static int? direction({required double distance, required double velocity}) {
    if (!distance.isFinite || !velocity.isFinite) {
      return null;
    }
    if (distance.abs() < 48 && velocity.abs() < 520) {
      return null;
    }
    final signed = velocity.abs() >= 520 ? velocity : distance;
    return signed < 0 ? 1 : -1;
  }
}
