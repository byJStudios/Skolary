import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/data/sync/revision_sync_coordinator.dart';

void main() {
  testWidgets(
    'automatic sync startup, coalesced writes, lifecycle and reconnect',
    (tester) async {
      final stream = StreamController<void>.broadcast(sync: true);
      var calls = 0;
      final center = RevisionSyncCoordinator(
        changes: stream.stream,
        sessionActive: () => true,
        pollInterval: const Duration(seconds: 20),
        debounce: const Duration(seconds: 2),
        runStep: () async {
          calls++;
          return const RevisionReplicaResult(RevisionReplicaStatus.current);
        },
      );
      try {
        await tester.pump();
        expect(calls, 1);
        expect(center.lastConfirmed, isNotNull);
        stream.add(null);
        stream.add(null);
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 2);
        center.didChangeAppLifecycleState(AppLifecycleState.paused);
        stream.add(null);
        await tester.pump(const Duration(seconds: 30));
        expect(calls, 2);
        center.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(calls, 3);
        center.onNetworkRestored();
        await tester.pump();
        expect(calls, 4);
        center.setEnabled(false);
        stream.add(null);
        await tester.pump(const Duration(seconds: 40));
        expect(calls, 4);
      } finally {
        center.dispose();
        await stream.close();
      }
    },
  );
  testWidgets(
    'published then received continues until confirmed, conflict stops loop',
    (tester) async {
      final stream = StreamController<void>.broadcast();
      final analytics = <bool>[];
      final results = [
        RevisionReplicaStatus.published,
        RevisionReplicaStatus.received,
        RevisionReplicaStatus.current,
        RevisionReplicaStatus.conflict,
      ];
      var calls = 0;
      final center = RevisionSyncCoordinator(
        changes: stream.stream,
        sessionActive: () => true,
        onAnalyticsResult: analytics.add,
        pollInterval: const Duration(minutes: 10),
        debounce: const Duration(seconds: 1),
        runStep: () async {
          final result = results[calls++];
          return RevisionReplicaResult(
            result,
            imported: result == RevisionReplicaStatus.received,
          );
        },
      );
      try {
        await tester.pump();
        expect(calls, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 2);
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 3);
        expect(center.revision, 1);
        expect(center.lastConfirmed, isNotNull);
        await center.check();
        expect(calls, 4);
        await tester.pump(const Duration(seconds: 10));
        expect(calls, 4);
        expect(center.result!.status, RevisionReplicaStatus.conflict);
        expect(analytics, [true]);
      } finally {
        center.dispose();
        await stream.close();
      }
    },
  );
  testWidgets(
    'reenable during a step discards stale confirmation and rechecks',
    (tester) async {
      final stream = StreamController<void>.broadcast(sync: true);
      final gate = Completer<RevisionReplicaResult>();
      var calls = 0;
      final center = RevisionSyncCoordinator(
        changes: stream.stream,
        sessionActive: () => true,
        debounce: const Duration(seconds: 1),
        runStep: () async {
          calls++;
          if (calls == 1) return gate.future;
          return const RevisionReplicaResult(RevisionReplicaStatus.current);
        },
      );
      try {
        await tester.pump();
        center.setEnabled(false);
        center.setEnabled(true);
        stream.add(null);
        gate.complete(
          const RevisionReplicaResult(RevisionReplicaStatus.current),
        );
        await tester.pump();
        expect(center.lastConfirmed, isNull);
        expect(center.dirty, isTrue);
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 2);
        expect(center.lastConfirmed, isNotNull);
        expect(center.dirty, isFalse);
      } finally {
        center.dispose();
        await stream.close();
      }
    },
  );
  testWidgets(
    'blocked attempt retains local dirty status without a retry loop',
    (tester) async {
      final stream = StreamController<void>.broadcast(sync: true);
      var calls = 0;
      final center = RevisionSyncCoordinator(
        changes: stream.stream,
        sessionActive: () => true,
        startEnabled: false,
        debounce: const Duration(seconds: 1),
        runStep: () async {
          calls++;
          return const RevisionReplicaResult(RevisionReplicaStatus.blocked);
        },
      );
      try {
        stream.add(null);
        center.setEnabled(true);
        await tester.pump();
        expect(center.dirty, isTrue);
        await tester.pump(const Duration(seconds: 10));
        expect(calls, 1);
      } finally {
        center.dispose();
        await stream.close();
      }
    },
  );
  testWidgets(
    'inflight requests never overlap and closed session does not continue',
    (tester) async {
      final stream = StreamController<void>.broadcast(sync: true);
      final gate = Completer<RevisionReplicaResult>();
      var active = true, calls = 0;
      final center = RevisionSyncCoordinator(
        changes: stream.stream,
        sessionActive: () => active,
        runStep: () async {
          calls++;
          return gate.future;
        },
      );
      try {
        await tester.pump();
        expect(calls, 1);
        center.onNetworkRestored();
        stream.add(null);
        expect(calls, 1);
        active = false;
        center.setEnabled(false);
        gate.complete(
          const RevisionReplicaResult(RevisionReplicaStatus.published),
        );
        await tester.pump(const Duration(seconds: 5));
        expect(calls, 1);
        expect(center.result, isNull);
        expect(center.lastConfirmed, isNull);
      } finally {
        center.dispose();
        await stream.close();
      }
    },
  );
}
