import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/sync_strings.dart';
import 'package:schul_manager_2/core/app_version.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_coordinator.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_service.dart';
import 'package:schul_manager_2/features/settings/private_web_receive_panel.dart';
import 'package:schul_manager_2/features/settings/private_web_storage_panel.dart';

void main() {
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  test('sync messages cover every language without broken Unicode', () {
    for (final language in languages) {
      final strings = SyncStrings(language);
      for (final message in SyncMessage.values) {
        expect(strings(message).trim(), isNotEmpty);
        expect(strings(message), isNot(contains('\uFFFD')));
      }
    }
  });
  testWidgets('dashboard hides routine checks and only opens auth on demand', (
    tester,
  ) async {
    final calls = <bool>[];
    var outcome = PrivateWebReceiveStatus.blocked;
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
            return PrivateWebReceiveResult(outcome);
          },
    );
    final t = SyncStrings('de');
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrivateWebReceiveNotice(center: center, language: 'de'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, [false]);
      final stable = JStudiosAppVersion.stableWebRelease;
      expect(
        find.text(t(SyncMessage.connect)),
        stable ? findsOneWidget : findsNothing,
      );
      await tester.tap(
        find.text(t(stable ? SyncMessage.syncNow : SyncMessage.refreshStatus)),
      );
      await tester.pumpAndSettle();
      expect(calls, [false, false]);
      outcome = PrivateWebReceiveStatus.authorizationRequired;
      await center.check();
      await tester.pumpAndSettle();
      expect(find.text(t(SyncMessage.connect)), findsOneWidget);
      outcome = PrivateWebReceiveStatus.current;
      await tester.tap(find.text(t(SyncMessage.connect)));
      await tester.pumpAndSettle();
      expect(calls, [false, false, false, true]);
      expect(find.byType(OutlinedButton), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      center.dispose();
    }
  });
  for (final language in languages) {
    testWidgets(
      'receive conflict stays read-only and storage warning renders in $language',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var checks = 0;
        final center = PrivateWebReceiveCoordinator(
          run:
              ({
                required interactive,
                required sessionActive,
                required mayImport,
              }) async {
                checks++;
                return const PrivateWebReceiveResult(
                  PrivateWebReceiveStatus.conflict,
                );
              },
          canImport: () => true,
        );

        final strings = SyncStrings(language);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    PrivateWebReceivePanel(center: center, language: language),
                    PrivateWebReceiveBadge(
                      center: center,
                      language: language,
                      onPressed: () {},
                    ),
                    PrivateWebReceiveNotice(center: center, language: language),
                    PrivateWebStoragePanel(language: language),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(checks, 0);
        expect(
          find.text(
            strings(
              JStudiosAppVersion.stableWebRelease
                  ? SyncMessage.webSyncDisabled
                  : SyncMessage.receiveDisabled,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.byTooltip(
            strings(
              JStudiosAppVersion.stableWebRelease
                  ? SyncMessage.webSyncDisabled
                  : SyncMessage.badgeOff,
            ),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(checks, 1);
        expect(find.text(strings(SyncMessage.receiveConflict)), findsOneWidget);
        expect(find.text(strings(SyncMessage.noticeConflict)), findsOneWidget);
        expect(find.byTooltip(strings(SyncMessage.badgeCheck)), findsOneWidget);
        final warning = find.text(strings(SyncMessage.storageWarning));
        await tester.ensureVisible(warning);
        await tester.pumpAndSettle();
        expect(warning, findsOneWidget);
        expect(find.text(strings(SyncMessage.storageUnknown)), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        center.dispose();
      },
    );
  }
}
