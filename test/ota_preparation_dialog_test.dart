import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_panel_model.dart';
import 'package:schul_manager_2/core/updates/ota_install_preparation.dart';
import 'package:schul_manager_2/core/updates/update_activity_gate.dart';
import 'package:schul_manager_2/features/settings/ota_update_panel_native.dart';
import 'package:schul_manager_2/features/settings/ota_workspace_host_native.dart';

import 'ota_manifest_test.dart' as fixture;
import 'ota_update_panel_test.dart' show FakeController, FakeSession;

class ReviewController extends FakeController
    implements OtaStagedInspectionModel {
  ReviewController(super.verified);
  int inspections = 0;
  bool valid = true;
  @override
  Future<bool> verifyStagedForInstallation() async {
    inspections++;
    return valid;
  }
}

void main() {
  late OtaManifest manifest;
  setUpAll(() async {
    final key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final public = await key.extractPublicKey();
    manifest = await OtaManifest.verify(
      await fixture.sign(fixture.payload(), key),
      OtaTrust(
        channel: OtaChannel.pilot,
        artifactOrigin: fixture.origin,
        webOrigin: fixture.webOrigin,
        keys: {'fixture': public.bytes},
      ),
      fixture.now,
    );
  });

  for (final scenario in [
    'success',
    'cancel',
    'invalid',
    'workspace removed',
  ]) {
    testWidgets('workspace preparation dialog: $scenario', (tester) async {
      final controller = ReviewController(manifest);
      final session = FakeSession(controller);
      final sync = UpdateActivityGate(), storage = UpdateActivityGate();
      final finish = Completer<void>();
      final pending = sync.run(() => finish.future);
      var shown = true;
      late StateSetter refresh;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return shown
                  ? OtaWorkspaceHost(
                      enabled: true,
                      language: 'en',
                      safeToNotify: () => false,
                      onOpenUpdates: () {},
                      openSession: () async => session,
                      prepareWorkspace: (safe, verify) => prepareOtaWorkspace(
                        syncParticipants: [sync.tryPause],
                        storageParticipants: [storage.tryPause],
                        stillSafe: safe,
                        verifyArtifact: verify,
                      ),
                      child: const Scaffold(
                        body: SingleChildScrollView(
                          child: OtaUpdatePanel(language: 'en'),
                        ),
                      ),
                    )
                  : const Scaffold(body: Text('Different workspace'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ota-download')));
      await tester.pump();
      controller.finish();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ota-review')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Installation check'), findsOneWidget);
      expect(sync.paused, isTrue);
      expect(storage.paused, isFalse);
      expect(controller.inspections, 0);
      if (scenario == 'cancel') {
        await tester.tap(find.text('Cancel'));
        await tester.pump();
        expect(sync.paused, isTrue);
        expect(find.text('Finishing check …'), findsOneWidget);
      } else if (scenario == 'invalid') {
        controller.valid = false;
      } else if (scenario == 'workspace removed') {
        refresh(() => shown = false);
        await tester.pump();
      }
      finish.complete();
      await pending;
      await tester.pumpAndSettle();
      expect(sync.paused || storage.paused, isFalse);
      expect(
        controller.inspections,
        (scenario == 'success' || scenario == 'invalid') ? 1 : 0,
      );
      if (scenario == 'success') {
        expect(
          find.text('Check passed. Nothing was installed.'),
          findsOneWidget,
        );
      } else if (scenario == 'cancel') {
        expect(find.text('Check cancelled.'), findsOneWidget);
      } else {
        expect(
          find.text('Preparation failed. The app remains unchanged.'),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Installation check'), findsNothing);
      if (shown) expect(controller.phase, OtaPhase.staged);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(session.closed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
