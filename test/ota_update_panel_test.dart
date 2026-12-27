import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/wavy_progress_indicator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_panel_model.dart';
import 'package:schul_manager_2/core/updates/ota_native_service.dart';
import 'package:schul_manager_2/features/settings/ota_update_panel_native.dart';

import 'ota_manifest_test.dart' as fixture;

class FakeController extends ChangeNotifier implements OtaUpdatePanelModel {
  FakeController(this.verified);
  final OtaManifest verified;
  @override
  OtaPhase phase = OtaPhase.idle;
  @override
  OtaManifest? get manifest => phase == OtaPhase.idle ? null : verified;
  @override
  int received = 0;
  @override
  int total = 100;
  @override
  bool get busy => phase == OtaPhase.checking || phase == OtaPhase.downloading;
  @override
  bool get cancellable => busy;
  int checks = 0, downloads = 0;
  Completer<void>? pending;
  @override
  Future<void> check() async {
    checks++;
    phase = OtaPhase.available;
    notifyListeners();
  }

  @override
  Future<void> download() async {
    downloads++;
    phase = OtaPhase.downloading;
    received = 50;
    pending = Completer<void>();
    notifyListeners();
    await pending!.future;
  }

  void finish() {
    received = total;
    phase = OtaPhase.staged;
    pending?.complete();
    pending = null;
    notifyListeners();
  }

  @override
  Future<void> discard() async {
    phase = OtaPhase.idle;
    notifyListeners();
  }

  @override
  void cancel() {
    phase = OtaPhase.idle;
    pending?.complete();
    pending = null;
    notifyListeners();
  }
}

class FakeSession implements OtaUpdatePanelSession {
  FakeSession(this.controller);
  @override
  final FakeController controller;
  bool closed = false;
  @override
  Future<void> close() async {
    closed = true;
    controller.dispose();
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
    'manual update panel handles version, progress, verified result and close',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = FakeController(manifest);
      final session = FakeSession(controller);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OtaUpdatePanel(
                language: 'de',
                openSession: () async => session,
              ),
            ),
          ),
        ),
      );
      expect(controller.checks, 0);
      await tester.tap(find.byKey(const ValueKey('ota-check')));
      await tester.pumpAndSettle();
      expect(find.text('Update verfügbar'), findsOneWidget);
      expect(find.text('v0.9.0 Pilot'), findsOneWidget);
      expect(controller.checks, 1);
      expect(controller.downloads, 0);
      expect(find.byKey(const ValueKey('ota-update-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('ota-release-notes')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('ota-download')));
      await tester.tap(find.byKey(const ValueKey('ota-download')));
      await tester.pump();
      expect(find.byType(WavyProgressIndicator), findsOneWidget);
      expect(
        tester
            .widget<WavyProgressIndicator>(find.byType(WavyProgressIndicator))
            .value,
        0.5,
      );
      expect(find.text('Abbrechen'), findsOneWidget);
      controller.finish();
      await tester.pumpAndSettle();
      expect(
        find.text('Download geprüft. Installation noch nicht verfügbar.'),
        findsOneWidget,
      );
      expect(controller.downloads, 1);
      await tester.tap(find.text('Download entfernen'));
      await tester.pumpAndSettle();
      expect(
        find.text('Download geprüft. Installation noch nicht verfügbar.'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(session.closed, isTrue);
    },
  );
  testWidgets('checking progress has breathing room below the button', (
    tester,
  ) async {
    final pending = Completer<OtaUpdatePanelSession>();
    final session = FakeSession(FakeController(manifest));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OtaUpdatePanel(
            language: 'de',
            openSession: () => pending.future,
          ),
        ),
      ),
    );
    final check = find.byKey(const ValueKey('ota-check'));
    await tester.tap(check);
    await tester.pump();
    final progress = find.byType(LinearProgressIndicator);
    expect(progress, findsOneWidget);
    expect(
      tester.getTopLeft(progress).dy - tester.getBottomLeft(check).dy,
      greaterThanOrEqualTo(12),
    );
    pending.complete(session);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('default build has no update panel', (tester) async {
    if (OtaNativeConfiguration.fromBuild() != null) return;
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: OtaUpdatePanel(language: 'de')),
      ),
    );
    expect(find.byKey(const ValueKey('ota-check')), findsNothing);
  });
}
