import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/sync/sync_coordinator.dart';
import 'package:schul_manager_2/data/sync/sync_service.dart';

void main() {
  test('Overview only retries a deferred cloud import', () {
    for (final status in JStudiosV080SyncStatus.values) {
      expect(
        JStudiosV080SyncCoordinator.shouldSyncOnOverview(status),
        status == JStudiosV080SyncStatus.cloudPending,
      );
    }
  });

  test('Periodic cloud checks wait after successful or failed completion', () {
    final now = DateTime.utc(2026, 11, 18, 10);
    expect(JStudiosV080SyncCoordinator.shouldPollCloud(null, now), isTrue);
    expect(JStudiosV080SyncCoordinator.shouldPollCloud(now, now), isFalse);
    expect(
      JStudiosV080SyncCoordinator.shouldPollCloud(
        now.subtract(const Duration(seconds: 74)),
        now,
      ),
      isFalse,
    );
    expect(
      JStudiosV080SyncCoordinator.shouldPollCloud(
        now.subtract(const Duration(seconds: 75)),
        now,
      ),
      isTrue,
    );
  });
}
