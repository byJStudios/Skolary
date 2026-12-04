import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/sync_strings.dart';
import 'package:schul_manager_2/data/sync/sync_coordinator.dart';
import 'package:schul_manager_2/data/sync/sync_service.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/features/settings/sync_panel.dart';

/// No real account, no network, no native coordinator timers.
class FixtureCoordinator extends ChangeNotifier
    implements JStudiosV080SyncCoordinator {
  @override
  bool get busy => false;
  @override
  bool get conflictDialogOpen => false;
  int resolved = 0, ended = 0;
  JStudiosV080Resolution? resolution;
  final fixture = JStudiosV080SyncPreview(
    local: JStudiosV080Snapshot(tables: {}),
    cloud: JStudiosV080Snapshot(tables: {}),
    cloudAt: DateTime.utc(2026, 11, 28),
    cloudEtag: 'fixture-etag',
  );
  @override
  Future<JStudiosV080SyncPreview?> conflictPreview() async => fixture;
  @override
  Future<void> resolve(
    JStudiosV080Resolution value, {
    required JStudiosV080SyncPreview preview,
  }) async {
    expect(identical(preview, fixture), isTrue);
    resolved++;
    resolution = value;
  }

  @override
  void endConflictPreview() {
    ended++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  test('every native typed outcome uses its complete translation, not diagnostic text', () {
    for (final language in languages) {
      final strings = SyncStrings(language);
      for (final outcome in NativeSyncOutcome.values) {
        final key = SyncMessage.values.byName(outcome.name);
        final result = JStudiosV080SyncResult(
          status: JStudiosV080SyncStatus.conflict,
          message: 'Fixture diagnostic',
          outcome: outcome,
        );
        expect(
          JStudiosV080StatusPresentation.description(result, language),
          strings(key),
        );
        expect(strings(key), isNot(contains('\uFFFD')));
      }
      for (final status in JStudiosV080SyncStatus.values) {
        expect(
          JStudiosV080StatusPresentation.name(status, language: language),
          isNotEmpty,
        );
      }
    }
  });
  for (final language in languages) {
    testWidgets('native conflict requires second confirmation in $language', (
      tester,
    ) async {
      final center = FixtureCoordinator();
      final strings = SyncStrings(language);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => JStudiosV080ConflictDialog.open(
                  context,
                  center,
                  language: language,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.text(strings(SyncMessage.nativeConflictTitle)),
        findsOneWidget,
      );
      final replace = find.text(strings(SyncMessage.nativeReplaceCloud));
      await tester.ensureVisible(replace);
      await tester.tap(replace);
      await tester.pumpAndSettle();
      expect(center.resolved, 0);
      expect(
        find.textContaining(strings(SyncMessage.nativeConfirmLocal)),
        findsOneWidget,
      );
      expect(
        find.textContaining(strings(SyncMessage.nativeConfirmSafety)),
        findsOneWidget,
      );
      await tester.tap(find.text(strings(SyncMessage.cancel)));
      await tester.pumpAndSettle();
      expect(center.resolved, 0);
      expect(center.ended, 1);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(replace);
      await tester.tap(replace);
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings(SyncMessage.confirm)));
      await tester.pumpAndSettle();
      expect(center.resolved, 1);
      expect(center.resolution, JStudiosV080Resolution.local);
      expect(center.ended, 2);
      expect(tester.takeException(), isNull);
      center.dispose();
    });
  }
}
