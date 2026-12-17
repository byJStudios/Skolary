import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/updates/ota_install_preparation.dart';
import 'package:schul_manager_2/core/updates/update_activity_gate.dart';
import 'package:schul_manager_2/core/updates/web_workspace_update_bridge.dart';
import 'package:schul_manager_2/features/settings/web_workspace_update_host.dart';

void main() {
  testWidgets(
    'signed-in update drains before verification and holds until navigation',
    (tester) async {
      WebWorkspaceUpdateHandler? request;
      final sync = UpdateActivityGate();
      final storage = UpdateActivityGate();
      final pending = Completer<void>();
      final existing = sync.run(() => pending.future);
      var verifies = 0, handoffs = 0;
      var active = true;
      await tester.pumpWidget(
        MaterialApp(
          home: WebWorkspaceUpdateHost(
            enabled: true,
            language: 'en',
            workspaceActive: () => active,
            bind: (handler) {
              request = handler;
              return () {
                request = null;
              };
            },
            prepare: (safe, verify) => prepareOtaWorkspace(
              syncParticipants: [sync.tryPause],
              storageParticipants: [storage.tryPause],
              stillSafe: safe,
              verifyArtifact: verify,
            ),
            child: const Scaffold(body: Text('Overview')),
          ),
        ),
      );
      Future<bool> verify() async {
        verifies++;
        return true;
      }

      bool handoff() {
        handoffs++;
        expect(sync.paused, isTrue);
        expect(storage.paused, isTrue);
        return true;
      }

      final result = request!(verify, handoff);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(sync.paused, isTrue);
      expect(verifies, 0);
      expect(await request!(verify, handoff), isFalse);
      pending.complete();
      await existing;
      await tester.pump();
      await tester.pump();
      expect(verifies, 1);
      expect(handoffs, 1);
      expect(storage.paused, isTrue);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(
        await result,
        isFalse,
      ); // no browser navigation in a widget fixture
      expect(sync.paused, isFalse);
      expect(storage.paused, isFalse);
      active = false;
      expect(await request!(verify, handoff), isFalse);
      expect(handoffs, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(request, isNull);
    },
  );
  testWidgets(
    'cancellation while draining leaves data operation intact and never hands off',
    (tester) async {
      WebWorkspaceUpdateHandler? request;
      final sync = UpdateActivityGate(), storage = UpdateActivityGate();
      final pending = Completer<void>();
      final existing = sync.run(() => pending.future);
      var verified = 0, handed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: WebWorkspaceUpdateHost(
            enabled: true,
            language: 'en',
            workspaceActive: () => true,
            bind: (handler) {
              request = handler;
              return () {};
            },
            prepare: (safe, verify) => prepareOtaWorkspace(
              syncParticipants: [sync.tryPause],
              storageParticipants: [storage.tryPause],
              stillSafe: safe,
              verifyArtifact: verify,
            ),
            child: const Scaffold(body: Text('Overview')),
          ),
        ),
      );
      final result = request!(
        () async {
          verified++;
          return true;
        },
        () {
          handed++;
          return true;
        },
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(sync.paused, isTrue);
      await tester.tap(find.byType(TextButton));
      await tester.pump();
      expect(sync.paused, isTrue);
      pending.complete();
      await existing;
      await tester.pumpAndSettle();
      expect(await result, isFalse);
      expect(verified, 0);
      expect(handed, 0);
      expect(sync.paused, isFalse);
      expect(storage.paused, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'an open editor route blocks workspace update before reservations',
    (tester) async {
      WebWorkspaceUpdateHandler? request;
      var prepares = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: WebWorkspaceUpdateHost(
            enabled: true,
            language: 'en',
            workspaceActive: () => true,
            bind: (handler) {
              request = handler;
              return () {};
            },
            prepare: (safe, verify) async {
              prepares++;
              return null;
            },
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const Scaffold(body: Text('Unsaved editor')),
                    ),
                  ),
                  child: const Text('Editor'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Editor'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved editor'), findsOneWidget);
      expect(await request!(() async => true, () => true), isFalse);
      expect(prepares, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'analytics bridge follows its own admitted lease, not handoff readiness',
    (tester) async {
      ValueChanged<bool>? report;
      final results = <bool>[];
      bool active = true;
      await tester.pumpWidget(
        MaterialApp(
          home: WebWorkspaceUpdateHost(
            enabled: true,
            language: 'en',
            workspaceActive: () => false,
            prepare: (_, _) async => null,
            onAnalyticsResult: results.add,
            analyticsActive: () => active,
            bind: (_) => () {},
            bindAnalytics: (callback) {
              report = callback;
              return () => report = null;
            },
            child: const Scaffold(body: Text('Workspace')),
          ),
        ),
      );
      report!(true);
      expect(results, [true]);
      active = false;
      report!(false);
      expect(results, [true]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(report, isNull);
    },
  );
}
