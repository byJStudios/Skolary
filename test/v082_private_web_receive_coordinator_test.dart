import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/workspace_edit_gate.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_coordinator.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_service.dart';

void main() {
  testWidgets(
    'manual retry is visible and explicit reconnect preserves the account gate',
    (tester) async {
      final calls = <bool>[];
      final analytics = <bool>[];
      final pending = Completer<void>();
      final center = PrivateWebReceiveCoordinator(
        startEnabled: true,
        onAnalyticsResult: analytics.add,
        canImport: () => true,
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) async {
              calls.add(interactive);
              if (calls.length == 2) await pending.future;
              return const PrivateWebReceiveResult(
                PrivateWebReceiveStatus.blocked,
                diagnosticCode: 'W01',
              );
            },
      );
      try {
        await tester.pump();
        expect(calls, [false]);
        center.didChangeAppLifecycleState(AppLifecycleState.inactive);
        final retry = center.syncNow(reconnect: true);
        expect(center.manualBusy, isTrue);
        expect(calls, [false, true]);
        pending.complete();
        await retry;
        expect(center.manualBusy, isFalse);
        expect(center.result?.diagnosticCode, 'W01');
        expect(analytics, [false, false]);
      } finally {
        center.dispose();
      }
    },
  );

  testWidgets(
    'visible inactive installed web app can sync, hidden app cannot import',
    (tester) async {
      final allowed = <bool>[];
      final center = PrivateWebReceiveCoordinator(
        startEnabled: true,
        canImport: () => true,
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) async {
              allowed.add(mayImport());
              return const PrivateWebReceiveResult(
                PrivateWebReceiveStatus.current,
              );
            },
      );
      try {
        await tester.pump();
        center.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await center.syncNow();
        expect(allowed, [true, true]);
        center.didChangeAppLifecycleState(AppLifecycleState.hidden);
        await center.check();
        expect(allowed, [true, true]);
        await center.syncNow(reconnect: true);
        expect(allowed, [true, true, false]);
      } finally {
        center.dispose();
      }
    },
  );

  testWidgets(
    'manual refresh joins the running sync until its real completion',
    (tester) async {
      final gate = Completer<void>();
      var calls = 0;
      var completed = false;
      final modes = <bool>[];
      final center = PrivateWebReceiveCoordinator(
        startEnabled: true,
        canImport: () => true,
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) async {
              calls++;
              modes.add(interactive);
              await gate.future;
              return const PrivateWebReceiveResult(
                PrivateWebReceiveStatus.received,
                imported: true,
              );
            },
      );
      try {
        await tester.pump();
        expect(
          calls,
          1,
          reason: 'startup should have exactly one admitted operation',
        );
        expect(
          center.busy,
          isTrue,
          reason: 'startup must be awaiting the fixture gate',
        );
        expect(modes, [false]);
        final manual = center.syncNow().then((_) => completed = true);
        await tester.pump();
        expect(completed, isFalse);
        expect(center.manualBusy, isTrue);
        expect(calls, 1);
        gate.complete();
        await manual;
        expect(center.revision, 1);
        expect(center.manualBusy, isFalse);
        expect(calls, 1);
      } finally {
        center.dispose();
      }
    },
  );

  test('read-only destinations do not restrict sync; editing does', () {
    var idle = 0;
    final gate = WorkspaceEditGate(canBegin: () => true, onIdle: () => idle++);
    expect(gate.active, isFalse);
    final edit = gate.tryBegin()!;
    expect(gate.active, isTrue);
    edit();
    expect(gate.active, isFalse);
    expect(idle, 1);
    gate.close();
  });
  testWidgets('explicit enable, dashboard polling, lifecycle and disable', (
    tester,
  ) async {
    var calls = 0, interactiveCalls = 0;
    var dashboard = false;
    final center = PrivateWebReceiveCoordinator(
      canImport: () => dashboard,
      pollInterval: const Duration(seconds: 5),
      run:
          ({
            required interactive,
            required sessionActive,
            required mayImport,
          }) async {
            calls++;
            if (interactive) interactiveCalls++;
            expect(sessionActive(), isTrue);
            return PrivateWebReceiveResult(
              mayImport()
                  ? PrivateWebReceiveStatus.received
                  : PrivateWebReceiveStatus.paused,
              imported: mayImport(),
            );
          },
    );
    try {
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 0);
      await center.enable();
      expect(calls, 1);
      expect(interactiveCalls, 1);
      expect(center.result!.status, PrivateWebReceiveStatus.paused);
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 1);
      dashboard = true;
      await center.check();
      expect(center.revision, 1);
      expect(calls, 2);
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 3);
      center.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 3);
      center.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(calls, 4);
      center.disable();
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 4);
    } finally {
      center.dispose();
    }
  });
  testWidgets('in-flight operation cannot import after disable or overlap', (
    tester,
  ) async {
    final gate = Completer<void>();
    var calls = 0;
    final center = PrivateWebReceiveCoordinator(
      canImport: () => true,
      run:
          ({
            required interactive,
            required sessionActive,
            required mayImport,
          }) async {
            calls++;
            await gate.future;
            expect(sessionActive(), isFalse);
            expect(mayImport(), isFalse);
            return const PrivateWebReceiveResult(
              PrivateWebReceiveStatus.blocked,
            );
          },
    );
    try {
      final first = center.enable();
      await center.check();
      expect(calls, 1);
      center.disable();
      gate.complete();
      await first;
      expect(center.revision, 0);
      expect(center.result, isNull);
    } finally {
      center.dispose();
    }
  });
  testWidgets(
    'update reservation drains admitted receive and prevents new work',
    (tester) async {
      final gate = Completer<void>();
      var calls = 0;
      final center = PrivateWebReceiveCoordinator(
        startEnabled: true,
        canImport: () => true,
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) async {
              calls++;
              if (calls == 1) await gate.future;
              expect(sessionActive(), isTrue);
              return const PrivateWebReceiveResult(
                PrivateWebReceiveStatus.current,
              );
            },
      );
      try {
        await tester.pump();
        expect(calls, 1);
        final pause = center.pauseForUpdate()!;
        expect(pause.active, isTrue);
        expect(pause.quiescent, isFalse);
        await center.check(interactive: true);
        expect(calls, 1);
        gate.complete();
        await tester.pump();
        await pause.drained;
        expect(pause.quiescent, isTrue);
        await center.check();
        expect(calls, 1);
        pause.release();
        await tester.pump();
        expect(calls, 2);
      } finally {
        center.dispose();
      }
    },
  );
  testWidgets('automatic startup never requests an interactive popup', (
    tester,
  ) async {
    final calls = <bool>[];
    final center = PrivateWebReceiveCoordinator(
      startEnabled: true,
      canImport: () => true,
      run:
          ({
            required interactive,
            required sessionActive,
            required mayImport,
          }) async {
            calls.add(interactive);
            return const PrivateWebReceiveResult(
              PrivateWebReceiveStatus.blocked,
            );
          },
    );
    try {
      await tester.pump();
      expect(center.enabled, isTrue);
      expect(calls, [false]);
      await center.check(interactive: true);
      expect(calls, [false, true]);
      center.disable();
      await tester.pump(const Duration(seconds: 80));
      expect(calls, [false, true]);
    } finally {
      center.dispose();
    }
  });

  testWidgets(
    'resume during a paused popup receive schedules one silent retry',
    (tester) async {
      final gate = Completer<void>();
      final calls = <bool>[];
      bool? observedImport;
      final center = PrivateWebReceiveCoordinator(
        canImport: () => true,
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) async {
              calls.add(interactive);
              if (calls.length == 1) {
                await gate.future;
                return const PrivateWebReceiveResult(
                  PrivateWebReceiveStatus.paused,
                );
              }
              observedImport = mayImport();
              return const PrivateWebReceiveResult(
                PrivateWebReceiveStatus.received,
                imported: true,
              );
            },
      );
      try {
        final first = center.enable();
        center.didChangeAppLifecycleState(AppLifecycleState.inactive);
        center.didChangeAppLifecycleState(AppLifecycleState.resumed);
        gate.complete();
        await first;
        await tester.pump();
        await tester.pump();
        expect(calls, [true, false]);
        expect(observedImport, isTrue);
        expect(center.result?.status, PrivateWebReceiveStatus.received);
        expect(center.revision, 1);
      } finally {
        center.dispose();
      }
    },
  );

  testWidgets(
    'resume during a failed authorization never opens a second popup',
    (tester) async {
      final gate = Completer<void>();
      final calls = <bool>[];
      final center = PrivateWebReceiveCoordinator(
        canImport: () => true,
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) async {
              calls.add(interactive);
              await gate.future;
              return const PrivateWebReceiveResult(
                PrivateWebReceiveStatus.authorizationRequired,
              );
            },
      );
      try {
        final first = center.enable();
        center.didChangeAppLifecycleState(AppLifecycleState.inactive);
        center.didChangeAppLifecycleState(AppLifecycleState.resumed);
        gate.complete();
        await first;
        await tester.pump();
        expect(calls, [true]);
        expect(
          center.result?.status,
          PrivateWebReceiveStatus.authorizationRequired,
        );
      } finally {
        center.dispose();
      }
    },
  );
}
