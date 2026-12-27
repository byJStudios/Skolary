import 'dart:async';

import 'package:schul_manager_2/features/settings/ota_surface.dart';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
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

class InstallController extends FakeController implements OtaInstallModel {
  InstallController(super.verified);
  int inspections = 0, installs = 0, cancellations = 0, settings = 0;
  bool valid = true;
  Completer<OtaInstallOutcome>? handoff;
  bool Function()? reserved;

  @override
  bool get canInstall => true;
  @override
  Future<bool> verifyStagedForInstallation() async {
    inspections++;
    return valid;
  }

  @override
  Future<OtaInstallOutcome> installStaged(bool Function() safe) async {
    expect(safe(), isTrue);
    expect(reserved?.call(), isTrue);
    installs++;
    handoff = Completer<OtaInstallOutcome>();
    return handoff!.future;
  }

  @override
  Future<bool> cancelInstallation() async {
    cancellations++;
    if (handoff?.isCompleted == false) {
      handoff!.complete(OtaInstallOutcome.cancelled);
    }
    return true;
  }

  @override
  Future<bool> openSourceSettings() async {
    settings++;
    return true;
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

  testWidgets(
    'global startup waits for safety then downloads in one existing dialog',
    (tester) async {
      var safe = false;
      final controller = InstallController(manifest);
      await tester.pumpWidget(
        MaterialApp(
          home: OtaWorkspaceHost(
            enabled: true,
            language: 'en',
            safeToNotify: () => safe,
            openSession: () async => FakeSession(controller),
            prepareWorkspace: (safe, verify) => prepareOtaWorkspace(
              syncParticipants: [],
              storageParticipants: [],
              stillSafe: safe,
              verifyArtifact: verify,
            ),
            child: const Scaffold(body: Text('Overview')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.checks, 1);
      expect(find.byType(AlertDialog), findsNothing);
      safe = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ota-notice-open')));
      await tester.pumpAndSettle();
      final route = ModalRoute.of(
        tester.element(find.byKey(const ValueKey('ota-download'))),
      );
      await tester.tap(find.byKey(const ValueKey('ota-download')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.downloads, 1);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(OtaProgress), findsOneWidget);
      expect(
        ModalRoute.of(tester.element(find.byType(OtaProgress))),
        same(route),
      );
      expect(find.text('50 %'), findsOneWidget);
      expect(find.text('50 B / 100 B'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final scenario in [
    'completed',
    'cancel download',
    'invalid',
    'cancel handoff',
    'source permission',
  ]) {
    testWidgets('one update action: $scenario', (tester) async {
      final controller = InstallController(manifest);
      final session = FakeSession(controller);
      final sync = UpdateActivityGate(), storage = UpdateActivityGate();
      controller.reserved = () => sync.paused && storage.paused;
      await tester.pumpWidget(
        MaterialApp(
          home: OtaWorkspaceHost(
            enabled: true,
            language: 'en',
            safeToNotify: () => false,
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
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Update now'), findsOneWidget);
      await tester.tap(find.text('Update now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.downloads, 1);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(OtaProgress), findsOneWidget);
      expect(controller.installs, 0);
      if (scenario == 'cancel download') {
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Cancel'),
          ),
        );
        await tester.pumpAndSettle();
        expect(controller.installs, 0);
        expect(find.text('Update cancelled.'), findsOneWidget);
      } else {
        controller.valid = scenario != 'invalid';
        controller.finish();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        if (scenario == 'invalid') {
          expect(controller.installs, 0);
          expect(find.text('Update not completed. Try again.'), findsOneWidget);
        } else {
          expect(controller.installs, 1);
          expect(sync.paused && storage.paused, isTrue);
          if (scenario == 'cancel handoff') {
            await tester.tap(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.text('Cancel'),
              ),
            );
            await tester.pumpAndSettle();
            expect(controller.cancellations, 1);
            expect(find.text('Update cancelled.'), findsOneWidget);
          } else {
            controller.handoff!.complete(
              scenario == 'completed'
                  ? OtaInstallOutcome.completed
                  : OtaInstallOutcome.sourcePermissionRequired,
            );
            await tester.pumpAndSettle();
            if (scenario == 'completed') {
              expect(
                find.textContaining('Android reports installation complete'),
                findsOneWidget,
              );
            } else {
              expect(controller.settings, 0);
              expect(find.text('Android settings'), findsOneWidget);
              await tester.tap(find.text('Android settings'));
              await tester.pumpAndSettle();
              expect(controller.settings, 1);
              expect(find.text('Install'), findsOneWidget);
            }
          }
        }
      }
      expect(sync.paused || storage.paused, isFalse);
      if (scenario != 'source permission') {
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(session.closed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Android inactive dialog can prepare and install; native handoff still explicit',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final controller = InstallController(manifest);
      final session = FakeSession(controller);
      final sync = UpdateActivityGate(), storage = UpdateActivityGate();
      controller.reserved = () => sync.paused && storage.paused;
      await tester.pumpWidget(
        MaterialApp(
          home: OtaWorkspaceHost(
            enabled: true,
            language: 'en',
            safeToNotify: () => false,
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
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.tap(find.text('Update now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.downloads, 1);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(OtaProgress), findsOneWidget);
      controller.finish();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.installs, 1);
      expect(sync.paused && storage.paused, isTrue);
      controller.handoff!.complete(OtaInstallOutcome.completed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(sync.paused || storage.paused, isFalse);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Windows launched setup holds storage reservations until workspace closes',
    (tester) async {
      final controller = InstallController(manifest);
      final session = FakeSession(controller);
      final sync = UpdateActivityGate(), storage = UpdateActivityGate();
      controller.reserved = () => sync.paused && storage.paused;
      await tester.pumpWidget(
        MaterialApp(
          home: OtaWorkspaceHost(
            enabled: true,
            language: 'en',
            safeToNotify: () => false,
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
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Update now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      controller.finish();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.installs, 1);
      controller.handoff!.complete(OtaInstallOutcome.launched);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Setup started. Skolary will close.'),
        findsOneWidget,
      );
      expect(sync.paused && storage.paused, isTrue);
      expect(find.text('Close'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(sync.paused || storage.paused, isFalse);
      expect(session.closed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
