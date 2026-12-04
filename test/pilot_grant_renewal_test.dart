import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/pilot_grant_renewal.dart';

void main() {
  final start = DateTime.utc(2026, 12, 4);
  bool due(Duration age, {Duration lifetime = const Duration(days: 1)}) =>
      PilotGrantRenewalPolicy.due(
        issued: start.millisecondsSinceEpoch,
        expires: start.add(lifetime).millisecondsSinceEpoch,
        now: start.add(age),
      );

  test('24-hour signed grants renew at half their lifetime', () {
    expect(due(Duration.zero), isFalse);
    expect(due(const Duration(hours: 11, minutes: 59)), isFalse);
    expect(due(const Duration(hours: 12)), isTrue);
    expect(due(const Duration(days: 1)), isTrue);
  });

  test('a proposed seven-day lifetime would refresh after one day', () {
    const lifetime = Duration(days: 7);
    expect(
      due(const Duration(hours: 23, minutes: 59), lifetime: lifetime),
      isFalse,
    );
    expect(due(const Duration(days: 1), lifetime: lifetime), isTrue);
    expect(due(lifetime, lifetime: lifetime), isTrue);
  });

  test('short legacy grant renews before expiry, not a fixed day later', () {
    const lifetime = Duration(minutes: 10);
    expect(due(const Duration(minutes: 4), lifetime: lifetime), isFalse);
    expect(due(const Duration(minutes: 5), lifetime: lifetime), isTrue);
  });

  test('invalid or backwards clock values always require checking', () {
    expect(due(const Duration(seconds: -1)), isTrue);
    expect(due(Duration.zero, lifetime: Duration.zero), isTrue);
    expect(due(Duration.zero, lifetime: const Duration(seconds: -1)), isTrue);
  });
}
