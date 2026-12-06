import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_install_preparation.dart';
import 'package:schul_manager_2/core/updates/update_activity_gate.dart';

void main() {
  test('drains sync before reserving its local storage dependencies', () async {
    final sync = UpdateActivityGate();
    final storage = UpdateActivityGate();
    final finish = Completer<void>();
    final running = sync.run(() async {
      await finish.future;
      await storage.run(() async {});
    });
    final preparing = prepareOtaWorkspace(
      syncParticipants: [sync.tryPause],
      storageParticipants: [storage.tryPause],
      stillSafe: () => true,
      verifyArtifact: () async {
        expect(sync.idle && storage.idle, isTrue);
        expect(sync.paused && storage.paused, isTrue);
        return true;
      },
    );
    expect(sync.paused, isTrue);
    expect(storage.paused, isFalse);
    finish.complete();
    await running;
    final lease = await preparing;
    expect(lease?.quiescent, isTrue);
    await expectLater(
      storage.run(() async {}),
      throwsA(isA<UpdatePreparationInProgress>()),
    );
    lease!.release();
    lease.release();
    expect(sync.paused || storage.paused, isFalse);
  });

  test('a reservation conflict releases only this attempt', () async {
    final sync = UpdateActivityGate();
    final storage = UpdateActivityGate();
    final occupied = storage.tryPause()!;
    final lease = await prepareOtaWorkspace(
      syncParticipants: [sync.tryPause],
      storageParticipants: [storage.tryPause],
      stillSafe: () => true,
      verifyArtifact: () async => throw StateError('must not verify'),
    );
    expect(lease, isNull);
    expect(sync.paused, isFalse);
    expect(occupied.active, isTrue);
    occupied.release();
  });

  for (final scenario in [
    'invalid artifact',
    'verification error',
    'changed workspace',
  ]) {
    test('releases reservations after $scenario', () async {
      final sync = UpdateActivityGate();
      final storage = UpdateActivityGate();
      var safe = true;
      final lease = await prepareOtaWorkspace(
        syncParticipants: [sync.tryPause],
        storageParticipants: [storage.tryPause],
        stillSafe: () => safe,
        verifyArtifact: () async {
          if (scenario == 'verification error') throw StateError('failed');
          if (scenario == 'changed workspace') safe = false;
          return scenario != 'invalid artifact';
        },
      );
      expect(lease, isNull);
      expect(sync.paused || storage.paused, isFalse);
    });
  }

  test(
    'timeout never cancels admitted data operation or verifies artifact',
    () async {
      final sync = UpdateActivityGate();
      final storage = UpdateActivityGate();
      final finish = Completer<void>();
      final running = sync.run(() => finish.future);
      var verified = false;
      final lease = await prepareOtaWorkspace(
        syncParticipants: [sync.tryPause],
        storageParticipants: [storage.tryPause],
        stillSafe: () => true,
        verifyArtifact: () async {
          verified = true;
          return true;
        },
        timeout: const Duration(milliseconds: 15),
      );
      expect(lease, isNull);
      expect(verified, isFalse);
      expect(sync.paused || storage.paused, isFalse);
      expect(sync.idle, isFalse);
      finish.complete();
      await running;
    },
  );

  test('verification timeout releases both groups', () async {
    final sync = UpdateActivityGate();
    final storage = UpdateActivityGate();
    final check = Completer<bool>();
    final lease = await prepareOtaWorkspace(
      syncParticipants: [sync.tryPause],
      storageParticipants: [storage.tryPause],
      stillSafe: () => true,
      verifyArtifact: () => check.future,
      timeout: const Duration(milliseconds: 20),
    );
    expect(lease, isNull);
    expect(sync.paused || storage.paused, isFalse);
    check.complete(true);
  });

  test('unsafe workspace never reserves participants', () async {
    final sync = UpdateActivityGate();
    final storage = UpdateActivityGate();
    final lease = await prepareOtaWorkspace(
      syncParticipants: [sync.tryPause],
      storageParticipants: [storage.tryPause],
      stillSafe: () => false,
      verifyArtifact: () async => throw StateError('must not verify'),
    );
    expect(lease, isNull);
    expect(sync.paused || storage.paused, isFalse);
  });
  test(
    'explicit local-only workspace can update without sync writers',
    () async {
      final storage = UpdateActivityGate();
      final lease = await prepareOtaWorkspace(
        syncParticipants: [],
        allowNoSyncParticipants: true,
        storageParticipants: [storage.tryPause],
        stillSafe: () => true,
        verifyArtifact: () async => storage.paused,
      );
      expect(lease?.quiescent, isTrue);
      expect(storage.paused, isTrue);
      lease!.release();
      expect(storage.paused, isFalse);
    },
  );

  test(
    'missing sync or storage remains rejected unless explicitly safe',
    () async {
      final storage = UpdateActivityGate();
      final absentSync = await prepareOtaWorkspace(
        syncParticipants: [],
        storageParticipants: [storage.tryPause],
        stillSafe: () => true,
        verifyArtifact: () async => throw StateError('must not verify'),
      );
      expect(absentSync, isNull);
      final absentStorage = await prepareOtaWorkspace(
        syncParticipants: [],
        allowNoSyncParticipants: true,
        storageParticipants: [],
        stillSafe: () => true,
        verifyArtifact: () async => throw StateError('must not verify'),
      );
      expect(absentStorage, isNull);
    },
  );
}
