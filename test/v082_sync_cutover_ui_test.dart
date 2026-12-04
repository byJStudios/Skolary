import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/sync_strings.dart';
import 'package:schul_manager_2/data/sync/sync_drain_gate.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_coordinator.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_service.dart';
import 'package:schul_manager_2/domain/sync/revision_conflict_review.dart';
import 'package:schul_manager_2/features/settings/revision_sync_panel.dart';

import 'v082_revision_reconciliation_checkpoint_test.dart' as fixture;

void main() {
  test(
    'seal waits for active work and never admits another operation',
    () async {
      final gate = SyncDrainGate();
      expect(gate.tryBegin(), isTrue);
      expect(gate.tryBegin(), isFalse);
      var drained = false;
      final sealing = gate.seal().then((_) => drained = true);
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      expect(gate.quiescent, isFalse);
      expect(gate.tryBegin(), isFalse);
      gate.finish();
      await sealing;
      expect(gate.quiescent, isTrue);
      expect(gate.tryBegin(), isFalse);
      await gate.seal();
    },
  );
  testWidgets(
    'browser legacy receive drains before migration and stays sealed',
    (tester) async {
      final completion = Completer<PrivateWebReceiveResult>();
      var calls = 0;
      final center = PrivateWebReceiveCoordinator(
        run:
            ({
              required interactive,
              required sessionActive,
              required mayImport,
            }) {
              calls++;
              return completion.future;
            },
        canImport: () => true,
        pollInterval: const Duration(seconds: 1),
      );
      final running = center.enable();
      final sealed = center.suspendForRevision();
      expect(center.revisionQuiescent, isFalse);
      await center.enable();
      await center.check();
      expect(calls, 1);
      completion.complete(
        const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked),
      );
      await running;
      expect(await sealed, isTrue);
      expect(center.enabled, isFalse);
      await center.enable();
      await center.check();
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 1);
      center.dispose();
    },
  );
  for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
    testWidgets('conflict dialog requires explicit choice in $language', (
      tester,
    ) async {
      final strings = SyncStrings(language);
      expect(strings(SyncMessage.pendingRetry), isNotEmpty);
      expect(strings(SyncMessage.pendingRetryConsent), isNotEmpty);
      expect(
        strings(SyncMessage.pendingRetryConsent),
        isNot(contains('\uFFFD')),
      );
      expect(strings.count(SyncMessage.archiveConsent, 17), contains('17'));
      expect(strings.count(SyncMessage.checkpointVerified, 19), contains('19'));
      expect(
        strings.count(SyncMessage.archiveConsent, 17),
        isNot(contains('{count}')),
      );
      final review = RevisionConflictReview.fromGraph(
        fixture.graph([
          fixture.root,
          fixture.child({1: 'First'}),
          fixture.child({1: 'Second'}),
        ]),
      )!;
      expect(review.conflicts, hasLength(1));
      Map<String, RevisionConflictChoice>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result =
                      await showDialog<Map<String, RevisionConflictChoice>>(
                        context: context,
                        builder: (_) => RevisionConflictDialog(
                          review: review,
                          language: language,
                        ),
                      );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(
        FilledButton,
        strings(SyncMessage.confirmChoices),
      );
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, strings(SyncMessage.versionA)),
      );
      await tester.tap(
        find.widgetWithText(ChoiceChip, strings(SyncMessage.versionA)),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(result, {
        review.conflicts.single.key: RevisionConflictChoice.first,
      });
    });
  }
}
