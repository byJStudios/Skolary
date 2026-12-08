import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/app_version.dart';
import 'package:schul_manager_2/core/sync_strings.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_coordinator.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_service.dart';
import 'package:schul_manager_2/features/settings/private_web_receive_panel.dart';

void main() {
  testWidgets('sync can resume from settings; stable UI has no preview title', (
    tester,
  ) async {
    var module = 1;
    var calls = 0;
    final center = PrivateWebReceiveCoordinator(
      canImport: () => privateWebSyncSafeModule(module),
      run:
          ({
            required interactive,
            required sessionActive,
            required mayImport,
          }) async {
            calls++;
            return PrivateWebReceiveResult(
              mayImport()
                  ? PrivateWebReceiveStatus.received
                  : PrivateWebReceiveStatus.paused,
              imported: mayImport(),
            );
          },
    );
    final t = SyncStrings('de');
    try {
      await center.enable();
      expect(center.result!.status, PrivateWebReceiveStatus.paused);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrivateWebReceivePanel(center: center, language: 'de'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final stable = JStudiosAppVersion.stableWebRelease;
      if (stable) {
        expect(find.text(t(SyncMessage.webSyncTitle)), findsOneWidget);
        expect(find.text(t(SyncMessage.receiveTitle)), findsNothing);
        expect(find.text(t(SyncMessage.webSyncPaused)), findsOneWidget);
      }
      module = 5;
      final action = find.text(
        t(stable ? SyncMessage.syncNow : SyncMessage.refreshStatus),
      );
      expect(action, findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(center.result!.status, PrivateWebReceiveStatus.received);
      expect(center.revision, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      center.dispose();
    }
  });
}
