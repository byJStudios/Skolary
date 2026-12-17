import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/core/updates/ota_panel_model.dart';
import 'package:schul_manager_2/core/updates/ota_workspace_coordinator.dart';
import 'package:schul_manager_2/features/settings/ota_update_panel_native.dart';
import 'package:schul_manager_2/features/settings/ota_workspace_host_native.dart';

import 'ota_manifest_test.dart' as fixture;
import 'ota_update_panel_test.dart' show FakeController, FakeSession;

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

  test('startup, calendar-day throttle, foreground-only polling and explicit download', () async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
    var now = DateTime(2026, 12, 5, 10);
    var opens = 0;
    final analytics = <bool>[];
    final c = OtaWorkspaceCoordinator(
      openSession: () async {
        opens++;
        return session;
      },
      safeToNotify: () => true,
      clock: () => now,
      onAnalyticsResult: analytics.add,
    );
    addTearDown(c.close);
    c.start(foreground: false);
    await c.checkAutomatically();
    expect(opens, 0);
    c.setForeground(true);
    await c.check();
    expect(opens, 1);
    expect(controller.checks, 1);
    expect(controller.downloads, 0);
    await c.checkAutomatically();
    expect(controller.checks, 1);
    now = now.add(const Duration(hours: 6));
    await c.checkAutomatically();
    expect(controller.checks, 1);
    now = DateTime(2026, 12, 6, 0, 1);
    c.setForeground(false);
    await c.checkAutomatically();
    expect(controller.checks, 1);
    c.setForeground(true);
    await c.check();
    expect(controller.checks, 2);
    expect(analytics, [true, true]);
    expect(opens, 1);
    expect(controller.downloads, 0);
  });

  test(
    'explicit manual check is not blocked by a stale foreground flag',
    () async {
      final session = FakeSession(FakeController(manifest));
      final c = OtaWorkspaceCoordinator(
        openSession: () async => session,
        safeToNotify: () => true,
        clock: () => DateTime(2026, 12, 5, 10),
      );
      addTearDown(c.close);
      c.start(foreground: false);
      await c.checkAutomatically();
      expect(session.controller.checks, 0);
      await c.check();
      expect(session.controller.checks, 1);
      expect(session.controller.phase, OtaPhase.available);
      expect(c.takeAnnouncement(), isNull);
      await c.checkAutomatically();
      expect(session.controller.checks, 1);
      c.setForeground(true);
      expect(c.takeAnnouncement(), manifest.build);
    },
  );

  test('scheduled check never discards active or verified download', () async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
    var now = DateTime(2026, 12, 5, 10);
    final c = OtaWorkspaceCoordinator(
      openSession: () async => session,
      safeToNotify: () => true,
      clock: () => now,
    );
    addTearDown(c.close);
    c.start(foreground: true);
    await c.check();
    final pending = controller.download();
    now = DateTime(2026, 12, 6, 0, 1);
    await c.checkAutomatically();
    expect(controller.checks, 1);
    controller.finish();
    await pending;
    await c.checkAutomatically();
    await c.check();
    expect(controller.phase, OtaPhase.staged);
    expect(controller.checks, 1);
    await controller.discard();
    await c.checkAutomatically();
    expect(controller.checks, 2);
  });

  test(
    'announcement deferred until safe and only consumed once per build',
    () async {
      final session = FakeSession(FakeController(manifest));
      var safe = false;
      final c = OtaWorkspaceCoordinator(
        openSession: () async => session,
        safeToNotify: () => safe,
      );
      addTearDown(c.close);
      c.start(foreground: true);
      await c.check();
      expect(c.takeAnnouncement(), isNull);
      safe = true;
      c.setForeground(false);
      expect(c.takeAnnouncement(), isNull);
      c.setForeground(true);
      expect(c.takeAnnouncement(), manifest.build);
      expect(c.takeAnnouncement(), isNull);
      await c.check();
      expect(c.takeAnnouncement(), isNull);
    },
  );

  test('closed workspace releases a late session without checking', () async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
    final opener = Completer<OtaUpdatePanelSession>();
    final c = OtaWorkspaceCoordinator(
      openSession: () => opener.future,
      safeToNotify: () => true,
    );
    c.start(foreground: true);
    final close = c.close();
    opener.complete(session);
    await close;
    expect(session.closed, isTrue);
    expect(controller.checks, 0);
  });

  test(
    'background during session opening defers first check until resumed',
    () async {
      final controller = FakeController(manifest);
      final session = FakeSession(controller);
      final opener = Completer<OtaUpdatePanelSession>();
      final c = OtaWorkspaceCoordinator(
        openSession: () => opener.future,
        safeToNotify: () => true,
      );
      addTearDown(c.close);
      c.start(foreground: true);
      final pending = c.check();
      c.setForeground(false);
      opener.complete(session);
      await pending;
      expect(controller.checks, 0);
      c.setForeground(true);
      await c.check();
      expect(controller.checks, 1);
    },
  );

  test(
    'failed session opening leaves app usable; manual retry succeeds',
    () async {
      final session = FakeSession(FakeController(manifest));
      var opens = 0;
      final c = OtaWorkspaceCoordinator(
        openSession: () async {
          if (++opens == 1) throw StateError('unavailable');
          return session;
        },
        safeToNotify: () => true,
      );
      addTearDown(c.close);
      c.start(foreground: true);
      await c.check();
      expect(c.failed, isTrue);
      expect(c.controller, isNull);
      await c.checkAutomatically();
      expect(opens, 1);
      await c.check();
      expect(c.failed, isFalse);
      expect(session.controller.checks, 1);
    },
  );

  testWidgets('one workspace retains download across settings navigation', (
    tester,
  ) async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
    var opens = 0;
    var showSettings = true;
    late StateSetter refresh;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            refresh = setState;
            return OtaWorkspaceHost(
              enabled: true,
              language: 'de',
              safeToNotify: () => false,
              onOpenUpdates: () {},
              openSession: () async {
                opens++;
                return session;
              },
              child: Scaffold(
                body: showSettings
                    ? const SingleChildScrollView(
                        child: OtaUpdatePanel(language: 'de'),
                      )
                    : const Text('Dashboard'),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(opens, 1);
    expect(controller.checks, 1);
    expect(controller.downloads, 0);
    await tester.tap(find.byKey(const ValueKey('ota-download')));
    await tester.pump();
    expect(controller.phase, OtaPhase.downloading);
    refresh(() => showSettings = false);
    await tester.pump();
    expect(session.closed, isFalse);
    expect(find.text('Dashboard'), findsOneWidget);
    controller.finish();
    await tester.pumpAndSettle();
    refresh(() => showSettings = true);
    await tester.pumpAndSettle();
    expect(controller.phase, OtaPhase.staged);
    expect(find.text('Download entfernen'), findsOneWidget);
    expect(opens, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(session.closed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deferred notification navigates only through user action', (
    tester,
  ) async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
    var safe = false;
    var visits = 0;
    late StateSetter refresh;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            refresh = setState;
            return OtaWorkspaceHost(
              enabled: true,
              language: 'de',
              safeToNotify: () => safe,
              onOpenUpdates: () => visits++,
              openSession: () async => session,
              child: const Scaffold(body: Text('Workspace')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ota-update-announcement')), findsNothing);
    refresh(() => safe = true);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ota-update-announcement')),
      findsOneWidget,
    );
    expect(visits, 0);
    await tester.tap(find.byKey(const ValueKey('ota-notice-open')));
    await tester.pumpAndSettle();
    expect(visits, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(session.closed, isTrue);
  });

  testWidgets(
    'update notice opens a direct dialog and shares download with settings',
    (tester) async {
      final controller = FakeController(manifest);
      final session = FakeSession(controller);
      var opens = 0;
      var settings = false;
      late StateSetter refresh;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return OtaWorkspaceHost(
                enabled: true,
                language: 'en',
                safeToNotify: () => !settings,
                openSession: () async {
                  opens++;
                  return session;
                },
                child: Scaffold(
                  body: settings
                      ? const SingleChildScrollView(
                          child: OtaUpdatePanel(language: 'en'),
                        )
                      : const Text('Dashboard'),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ota-update-announcement')),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ota-notice-open')));
      await tester.pumpAndSettle();
      expect(find.text('Skolary update'), findsOneWidget);
      expect(find.byKey(const ValueKey('ota-download')), findsOneWidget);
      expect(opens, 1);
      expect(controller.checks, 1);
      await tester.tap(find.byKey(const ValueKey('ota-download')));
      await tester.pump();
      expect(controller.phase, OtaPhase.downloading);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(session.closed, isFalse);
      controller.finish();
      await tester.pumpAndSettle();
      refresh(() => settings = true);
      await tester.pumpAndSettle();
      expect(find.text('Remove download'), findsOneWidget);
      expect(controller.downloads, 1);
      expect(controller.phase, OtaPhase.staged);
      expect(opens, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(session.closed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('workspace replacement closes its own update dialog', (
    tester,
  ) async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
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
                    safeToNotify: () => true,
                    openSession: () async => session,
                    child: const Scaffold(body: Text('Dashboard')),
                  )
                : const Scaffold(body: Text('Other workspace'));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ota-update-announcement')),
      findsOneWidget,
    );
    refresh(() => shown = false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ota-update-announcement')), findsNothing);
    expect(find.text('Other workspace'), findsOneWidget);
    expect(session.closed, isTrue);
    expect(controller.downloads, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('dismissing the notice does not download or reopen it', (
    tester,
  ) async {
    final controller = FakeController(manifest);
    final session = FakeSession(controller);
    var visits = 0;
    late StateSetter refresh;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            refresh = setState;
            return OtaWorkspaceHost(
              enabled: true,
              language: 'en',
              safeToNotify: () => true,
              onOpenUpdates: () => visits++,
              openSession: () async => session,
              child: const Scaffold(body: Text('Workspace')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final notice = find.byKey(const ValueKey('ota-update-announcement'));
    expect(notice, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ota-notice-later')));
    await tester.pumpAndSettle();
    refresh(() {});
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(visits, 0);
    expect(controller.downloads, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(session.closed, isTrue);
  });
  test(
    'same-day app restart restores offer and announces without network check',
    () async {
      final store = _CachedOfferFixture(manifest);
      final now = DateTime(2026, 12, 5, 10);
      final first = OtaWorkspaceCoordinator(
        openSession: () async => FakeSession(store.newController()),
        safeToNotify: () => true,
        clock: () => now,
      );
      first.start(foreground: true);
      await first.checkAutomatically();
      expect(first.takeAnnouncement(), manifest.build);
      expect(first.takeAnnouncement(), isNull);
      expect(store.network, 1);
      await first.close();
      final second = OtaWorkspaceCoordinator(
        openSession: () async => FakeSession(store.newController()),
        safeToNotify: () => true,
        clock: () => now,
      );
      addTearDown(second.close);
      second.start(foreground: true);
      await second.checkAutomatically();
      expect(store.network, 1);
      expect(second.takeAnnouncement(), manifest.build);
      expect(second.takeAnnouncement(), isNull);
      await second.checkAutomatically();
      expect(store.network, 1);
      await second.check();
      expect(store.network, 2);
      expect(second.takeAnnouncement(), isNull);
    },
  );

  test(
    'private owner rechecks a same-day cache on restart and after five minutes',
    () async {
      final store = _CachedOfferFixture(manifest)..cached = true;
      var now = DateTime(2026, 12, 17, 14);
      final c = OtaWorkspaceCoordinator(
        openSession: () async => FakeSession(store.newController()),
        safeToNotify: () => true,
        successRefreshInterval: const Duration(minutes: 5),
        clock: () => now,
      );
      addTearDown(c.close);
      c.start(foreground: true);
      await c.checkAutomatically();
      expect(store.network, 1);
      expect(c.takeAnnouncement(), manifest.build);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await c.checkAutomatically();
      expect(store.network, 1);
      now = now.add(const Duration(seconds: 1));
      await c.checkAutomatically();
      expect(store.network, 2);
      expect(c.takeAnnouncement(), isNull);
      c.setForeground(false);
      now = now.add(const Duration(minutes: 10));
      await c.checkAutomatically();
      expect(store.network, 2);
      c.setForeground(true);
      await c.checkAutomatically();
      expect(store.network, 3);
    },
  );

  test(
    'failed check retries after backoff, manual check is unrestricted',
    () async {
      final session = FakeSession(FakeController(manifest));
      var now = DateTime(2026, 12, 5, 10);
      var attempts = 0;
      final c = OtaWorkspaceCoordinator(
        openSession: () async {
          if (++attempts < 2) throw StateError('offline');
          return session;
        },
        safeToNotify: () => true,
        clock: () => now,
      );
      addTearDown(c.close);
      c.start(foreground: true);
      await c.checkAutomatically();
      expect(attempts, 1);
      now = now.add(const Duration(seconds: 59));
      await c.checkAutomatically();
      expect(attempts, 1);
      now = now.add(const Duration(seconds: 1));
      await c.checkAutomatically();
      expect(attempts, 2);
      expect(session.controller.checks, 1);
      await c.check();
      expect(session.controller.checks, 2);
    },
  );
}

class _CachedOfferFixture {
  _CachedOfferFixture(this.manifest);
  final OtaManifest manifest;
  bool cached = false;
  int network = 0;
  _CachedController newController() => _CachedController(this);
}

class _CachedController extends FakeController implements OtaDailyCheckModel {
  _CachedController(this.store) : super(store.manifest);
  final _CachedOfferFixture store;
  @override
  Future<void> check() async {
    store.network++;
    store.cached = true;
    await super.check();
  }

  @override
  Future<bool> restoreDailyCheck() async {
    if (!store.cached) return false;
    phase = OtaPhase.available;
    notifyListeners();
    return true;
  }
}
