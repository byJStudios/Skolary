import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/updates/update_pause_lease.dart';
import 'package:schul_manager_2/data/sync/sync_drain_gate.dart';
import 'package:schul_manager_2/data/sync/sync_coordinator.dart';
import 'package:schul_manager_2/data/sync/revision_sync_coordinator.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_controller.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_sync.dart';

import 'signature_v3_sync_test.dart' show MemoryCloud, MemoryStore, account;
import 'v082_signature_vault_codec_test.dart' show fixturePng;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List image;
  setUpAll(() async {
    image = await fixturePng(40);
  });

  test(
    'temporary pause waits for existing operation and resumes exactly once',
    () async {
      final gate = SyncDrainGate();
      var releases = 0;
      expect(gate.tryBegin(), isTrue);
      final lease = gate.tryPause(onRelease: () => releases++)!;
      expect(lease.active, isTrue);
      expect(lease.quiescent, isFalse);
      expect(gate.tryBegin(), isFalse);
      expect(gate.tryPause(), isNull);
      gate.finish();
      await lease.drained;
      expect(lease.quiescent, isTrue);
      expect(gate.tryBegin(), isFalse);
      lease.release();
      lease.release();
      expect(releases, 1);
      expect(gate.tryBegin(), isTrue);
      gate.finish();
    },
  );

  test(
    'permanent migration seal invalidates pause and cannot be undone',
    () async {
      final gate = SyncDrainGate();
      var releases = 0;
      expect(gate.tryBegin(), isTrue);
      final lease = gate.tryPause(onRelease: () => releases++)!;
      final sealing = gate.seal();
      expect(lease.active, isFalse);
      lease.release();
      expect(releases, 0);
      expect(gate.tryBegin(), isFalse);
      gate.finish();
      await Future.wait([sealing, lease.drained]);
      expect(gate.quiescent, isTrue);
      expect(gate.tryPause(), isNull);
      expect(gate.tryBegin(), isFalse);
    },
  );

  test('old pause cannot release a newer reservation', () async {
    final gate = SyncDrainGate();
    final first = gate.tryPause()!;
    first.release();
    final second = gate.tryPause()!;
    first.release();
    expect(second.active, isTrue);
    expect(gate.tryBegin(), isFalse);
    second.release();
    expect(gate.tryBegin(), isTrue);
    gate.finish();
  });

  test('group acquires all participants before waiting; failed acquisition rolls back', () async {
    final a = SyncDrainGate(), b = SyncDrainGate(), c = SyncDrainGate();
    final order = <String>[];
    final occupied = c.tryPause()!;
    expect(
      UpdatePauseGroup.tryAcquire([
        () => a.tryPause(onRelease: () => order.add('a')),
        () => b.tryPause(onRelease: () => order.add('b')),
        c.tryPause,
      ]),
      isNull,
    );
    expect(order, ['b', 'a']);
    expect(occupied.active, isTrue);
    expect(a.paused, isFalse);
    expect(b.paused, isFalse);
    occupied.release();
    expect(UpdatePauseGroup.tryAcquire([]), isNull);
    expect(a.tryBegin(), isTrue);
    final group = UpdatePauseGroup.tryAcquire([a.tryPause, b.tryPause])!;
    expect(group.quiescent, isFalse);
    expect(a.tryBegin(), isFalse);
    expect(b.tryBegin(), isFalse);
    a.finish();
    expect(await group.waitUntilReady(stillSafe: () => true), isTrue);
    expect(group.quiescent, isTrue);
    group.release();
    expect(a.paused, isFalse);
    expect(b.paused, isFalse);
  });

  test(
    'timeout releases only the preparation, not the already-running work',
    () async {
      final gate = SyncDrainGate();
      expect(gate.tryBegin(), isTrue);
      final group = UpdatePauseGroup.tryAcquire([gate.tryPause])!;
      expect(
        await group.waitUntilReady(
          stillSafe: () => true,
          timeout: const Duration(milliseconds: 1),
        ),
        isFalse,
      );
      expect(group.active, isFalse);
      expect(gate.paused, isFalse);
      expect(gate.tryBegin(), isFalse);
      gate.finish();
      expect(gate.tryBegin(), isTrue);
      gate.finish();
    },
  );

  test('changed workspace invalidates preparation after drain', () async {
    final a = SyncDrainGate(), b = SyncDrainGate();
    final group = UpdatePauseGroup.tryAcquire([a.tryPause, b.tryPause])!;
    expect(await group.waitUntilReady(stillSafe: () => false), isFalse);
    expect(a.paused, isFalse);
    expect(b.paused, isFalse);
    final next = UpdatePauseGroup.tryAcquire([a.tryPause, b.tryPause])!;
    await a.seal();
    expect(await next.waitUntilReady(stillSafe: () => true), isFalse);
    expect(a.sealed, isTrue);
    expect(b.paused, isFalse);
  });

  testWidgets(
    'native legacy startup is paused without opening school data or credentials',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final center = JStudiosV080SyncCoordinator(
        user: const MicrosoftUser(
          id: 'synthetic-user',
          tenantId: 'synthetic-tenant',
          email: 'fixture@example.invalid',
          displayName: 'Fixture',
        ),
      );
      final lease = center.pauseForUpdate()!;
      try {
        await lease.drained;
        await tester.pump();
        await center.synchronizeManually();
        await center.check();
        await tester.pump(const Duration(seconds: 12));
        expect(center.busy, isFalse);
        expect(center.lastAttempt, isNull);
        expect(lease.quiescent, isTrue);
      } finally {
        center.dispose();
        lease.release();
      }
      expect(lease.active, isFalse);
    },
  );

  testWidgets(
    'revision pause drains active step and preserves enabled and dirty state',
    (tester) async {
      final changes = StreamController<void>.broadcast(sync: true);
      final first = Completer<RevisionReplicaResult>();
      var calls = 0;
      final center = RevisionSyncCoordinator(
        changes: changes.stream,
        sessionActive: () => true,
        pollInterval: const Duration(seconds: 10),
        debounce: const Duration(seconds: 1),
        runStep: () async {
          calls++;
          if (calls == 1) return first.future;
          return const RevisionReplicaResult(RevisionReplicaStatus.current);
        },
      );
      try {
        await tester.pump();
        expect(calls, 1);
        final lease = center.pauseForUpdate()!;
        expect(lease.quiescent, isFalse);
        changes.add(null);
        center.setEnabled(false);
        expect(center.enabled, isTrue);
        await center.check();
        center.onNetworkRestored();
        first.complete(
          const RevisionReplicaResult(RevisionReplicaStatus.current),
        );
        await tester.pump();
        await lease.drained;
        expect(lease.quiescent, isTrue);
        expect(center.dirty, isTrue);
        expect(center.enabled, isTrue);
        await tester.pump(const Duration(seconds: 30));
        expect(calls, 1);
        lease.release();
        await tester.pump();
        expect(calls, 2);
        expect(center.dirty, isFalse);
        expect(center.enabled, isTrue);
        final closing = center.pauseForUpdate()!;
        center.dispose();
        expect(closing.active, isFalse);
        closing.release();
      } finally {
        center.dispose();
        await changes.close();
      }
    },
  );

  test(
    'signature pause preserves an in-flight CAS and later local edits',
    () async {
      final store = MemoryStore(account), cloud = MemoryCloud();
      final opening = Completer<SignatureV3Transport>();
      final c = SignatureV3Controller(
        store: store,
        sessionActive: () => true,
        openCloud: (_) => opening.future,
        debounce: const Duration(days: 1),
      );
      var disposed = false;
      try {
        store.edit({'A': image});
        final active = c.syncNow();
        final lease = c.pauseForUpdate()!;
        expect(lease.quiescent, isFalse);
        opening.complete(cloud);
        await active;
        await lease.drained;
        expect(lease.quiescent, isTrue);
        expect(cloud.commits, 1);
        store.edit({});
        c.localTemplatesChanged();
        await c.syncNow();
        expect(cloud.commits, 1);
        expect(store.value.snapshot.count, 0);
        lease.release();
        await c.syncNow();
        expect(cloud.commits, 2);
        expect(c.status, SignatureV3Status.ready);
        final closing = c.pauseForUpdate()!;
        c.dispose();
        disposed = true;
        expect(closing.active, isFalse);
        closing.release();
      } finally {
        // This test disposes explicitly above, or on early failure here.
        if (!disposed) c.dispose();
      }
    },
  );
}
