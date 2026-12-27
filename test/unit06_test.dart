import 'dart:async';

import 'package:schul_manager_2/data/sync/graph_client.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_coordinator.dart';
import 'package:schul_manager_2/features/settings/private_web_receive_panel.dart';
import 'package:schul_manager_2/features/settings/revision_sync_panel.dart';
import 'package:schul_manager_2/core/sync_strings.dart';

import 'dart:io';
import 'dart:convert';

import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/diagnostic_copy.dart';
import 'package:schul_manager_2/core/product_diagnostics.dart';
import 'package:schul_manager_2/core/product_device.dart';
import 'package:schul_manager_2/core/product_analytics_panel.dart';

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/features/settings/settings_browser.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/sync/sync_service.dart';
import 'package:schul_manager_2/data/sync/revision_sync_session_controller.dart';
import 'package:schul_manager_2/data/sync/revision_replica_service.dart';
import 'package:schul_manager_2/features/settings/sync_panel.dart';
import 'package:schul_manager_2/features/onboarding/legal_acceptance_dialog.dart';
import 'package:schul_manager_2/shared/widgets/subject_label.dart';

import 'v082_legal_acceptance_test.dart' show bundle;
import 'v111_settings_browser_test.dart' show tap;

class _Session extends ChangeNotifier implements RevisionSyncSessionController {
  @override
  bool get active => true;
  @override
  bool get busy => false;
  @override
  bool get failed => false;
  @override
  bool get attached => true;
  @override
  bool enabled = true;
  @override
  bool dirty = false;
  void change({bool enabled = true, bool dirty = false}) {
    this.enabled = enabled;
    this.dirty = dirty;
    notifyListeners();
  }

  @override
  int get revision => 0;
  @override
  bool matches(MicrosoftUser? user) => user?.id == 'example';
  @override
  RevisionReplicaResult result = const RevisionReplicaResult(
    RevisionReplicaStatus.current,
  );
  void markPending() {
    result = const RevisionReplicaResult(RevisionReplicaStatus.pending);
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const fonts = String.fromEnvironment('SET_FONTS');
  if (fonts.isNotEmpty) {
    setUpAll(() async {
      for (final family in ['Roboto', 'MaterialIcons']) {
        final loader = FontLoader(family);
        for (final name
            in family == 'Roboto'
                ? ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']
                : ['materialicons-regular.otf']) {
          loader.addFont(
            Future.value(
              ByteData.sublistView(File('$fonts/$name').readAsBytesSync()),
            ),
          );
        }
        await loader.load();
      }
    });
  }
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('measured labels follow constraints and scaling', (tester) async {
    Future<void> check(
      double width,
      double scale,
      String? code,
      String expected,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                child: SubjectLabel(
                  'Wirtschaft',
                  code,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text(expected), findsOneWidget);
    }

    await check(400, 1, 'WI', 'Wirtschaft');
    await check(48, 1, 'WI', 'WI');
    await check(400, 1, 'WI', 'Wirtschaft');
    await check(48, 1, null, 'Wirtschaft');
    await check(48, 1, 'extraordinary long abbreviation', 'Wirtschaft');
    await check(85, 2, 'WI', 'WI');
  });
  for (final lang in AppSettingsController.languages) {
    test('live summaries $lang', () {
      for (final key in DiagnosticMessage.values) {
        expect(DiagnosticCopy(lang)(key), isNotEmpty);
      }
      expect(signatureSummary(0, lang), isNot(contains('/')));
      expect(signatureSummary(3, lang, total: 4), contains('3/4'));
      expect(signatureSummary(4, lang, total: 4), isNot(contains('/')));
      String label(
        JStudiosV080SyncStatus status, {
        bool busy = false,
        NativeSyncFailure? failure,
      }) => JStudiosV080StatusPresentation.summary(
        JStudiosV080SyncResult(
          status: status,
          message: 'fixture',
          failure: failure,
        ),
        lang,
        busy: busy,
      );
      expect({
        label(JStudiosV080SyncStatus.current),
        label(JStudiosV080SyncStatus.current, busy: true),
        label(JStudiosV080SyncStatus.localPending),
        for (final f in NativeSyncFailure.values)
          label(JStudiosV080SyncStatus.error, failure: f),
      }, hasLength(6));
    });
  }
  test(
    'diagnostics respect consent changes, build, and closed schema',
    () async {
      var allowed = true;
      int sends = 0;
      final report = ProductDailyReport(
        day: analyticsUtcDay(DateTime.now()),
        installation: 'a' * 32,
        platform: ProductPlatform.windows,
        build: 97,
        device: 'Synthetic PC',
        channel: ProductChannel.windows,
        counts: {for (final m in ProductMetric.values) m: 0},
      );
      Future<bool> send({required int build, required bool revoke}) =>
          ProductAnalyticsTransport(
            endpoint: Uri.https(
              'skolary-pilot-authority.julianschmitz19.workers.dev',
              '/v1/analytics/daily',
            ),
            token: () async => 'fixture',
            active: () => true,
            enabled: () => allowed,
            consentRevision: 'a' * 32,
            diagnosticsBuild: build,
            diagnostics: () async {
              if (revoke) allowed = false;
              return {'width': 840};
            },
            client: MockClient((request) async {
              sends++;
              final payload = jsonDecode(request.body);
              expect(payload['v'], build == 97 ? 3 : 2);
              expect(
                payload['diagnostics'],
                build == 97 ? {'width': 840} : null,
              );
              return http.Response('{"result":{"accepted":true}}', 200);
            }),
          ).send(report);
      expect(await send(build: 97, revoke: false), true);
      expect(await send(build: 98, revoke: false), true);
      expect(await send(build: 97, revoke: true), false);
      expect(sends, 2);
      for (final value in [
        {'serial': '1234'},
        {'cpu': 'a@example.com'},
        {'width': -1},
        {'worker': 'yes'},
      ]) {
        expect(() => decodeDiagnostics(value), throwsFormatException);
      }
    },
  );
  testWidgets('native fields are filtered, cached and resized', (tester) async {
    const bridge = MethodChannel('jstudios/skolary/product_device');
    final messenger = tester.binding.defaultBinaryMessenger;
    int reads = 0;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      reads++;
      return {
        'cpu': 'Example CPU',
        'serial': 'unrelated',
        'os': 'Android 15',
        'ramMiB': 8192,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    final reader = ProductDiagnosticsReader(ProductPlatform.android);
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(780, 1688);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final first = await reader.read();
    expect(first['width'], 390);
    expect(first['cpu'], 'Example CPU');
    expect(first.containsKey('serial'), false);
    tester.view.physicalSize = const Size(1688, 780);
    expect((await reader.read())['width'], 844);
    expect(reads, 1);
  });
  testWidgets(
    'web and revision distinguish connection failures, expired sessions and uncertain writes',
    (tester) async {
      Object error = TimeoutException('fixture');
      final web = PrivateWebReceiveCoordinator(
        canImport: () => true,
        run: ({
          required interactive,
          required sessionActive,
          required mayImport,
        }) async => throw error,
      );
      final revision = _Session();
      addTearDown(revision.dispose);
      addTearDown(web.dispose);
      for (final failure in [
        TimeoutException('fixture'),
        const JStudiosV080GraphUnauthorized(),
        StateError('fixture'),
      ]) {
        error = failure;
        await web.enable();
        revision.result = RevisionReplicaResult.blocked(failure);
        for (final language in AppSettingsController.languages) {
          final t = SyncStrings(language);
          expect(
            PrivateWebReceivePanel(
              center: web,
              language: language,
            ).statusLabel(),
            t(
              failure is TimeoutException
                  ? SyncMessage.nativeConnection
                  : failure is JStudiosV080GraphUnauthorized
                  ? SyncMessage.receiveAuth
                  : SyncMessage.receiveBlocked,
            ),
          );
          final panel = RevisionSyncPanel(center: revision, language: language);
          expect(
            panel.statusLabel(),
            t(
              failure is TimeoutException
                  ? SyncMessage.nativeConnection
                  : failure is JStudiosV080GraphUnauthorized
                  ? SyncMessage.nativeReconnect
                  : SyncMessage.syncBlocked,
            ),
          );
        }
        web.disable();
      }
      revision.markPending();
      expect(
        RevisionSyncPanel(center: revision, language: 'de').statusLabel(),
        'Bestätigung offen',
      );
    },
  );
  if (fonts.isEmpty) return;
  late Directory dir;
  late JStudiosSchoolRepository repo;
  setUpAll(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    ffi.sqfliteFfiInit();
    dir = await Directory.systemTemp.createTemp('unit06_demo_');
    repo = await JStudiosSchoolRepository.open(
      tenantId: 'demo',
      userId: 'example',
      rootDirectory: dir.path,
      factory: ffi.databaseFactoryFfiNoIsolate,
    );
    for (final (name, code, value) in [
      ('Wirtschaftsinformatik', 'WI', 13),
      ('Informationswirtschaft', 'InWi', 20),
      ('Deutsch', 'D', 23),
      ('Betriebswirtschaftslehre', 'BWL', 27),
    ]) {
      final id = await repo.addSubject(name);
      await JStudiosV070Store(repo)
          .saveSubjectLabels(id, subject: code, teacher: '');
      await repo.addGrade(
        subjectId: id,
        gradeTenths: value,
        weight: 1,
        kind: 'written',
        semester: AppSettingsController().defaultSemester,
      );
    }
  });
  tearDownAll(() async {
    await repo.close();
    await dir.delete(recursive: true);
  });
  for (final mode in [
    AppThemeMode.light,
    AppThemeMode.dark,
    AppThemeMode.oled,
  ]) {
    testWidgets('synthetic full shell ${mode.name}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 960);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final session = _Session();
      addTearDown(session.dispose);
      final s = AppSettingsController()
        ..language = 'de'
        ..themeMode = mode
        ..reduceMotion = true;
      addTearDown(s.dispose);
      final key = GlobalKey();
      Future<void> capture(String label) async {
        if (fonts.isEmpty) return;
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory('build/unit06-shell').create(recursive: true);
          await File(
            'build/unit06-shell/Synthetic-Flutter-${mode.name}-$label.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: SchulManagerApp(
            settings: s,
            overviewRepository: repo,
            revisionSync: session,
            user: const MicrosoftUser(
              tenantId: 'demo',
              id: 'example',
              email: 'alex@example.invalid',
              displayName: 'Alex Beispiel',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('WI'), findsOneWidget);
      await capture('phone');
      tester.view.physicalSize = const Size(1440, 940);
      await tester.pumpAndSettle();
      expect(find.text('Wirtschaftsinformatik'), findsOneWidget);
      await capture('wide');
      tester.view.physicalSize = const Size(320, 840);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('v060-overview')),
        const Offset(0, -420),
      );
      await tester.pumpAndSettle();
      expect(find.text('WI'), findsOneWidget);
      await capture('small');
      tester.view.physicalSize = const Size(1440, 940);
      await tester.pumpAndSettle();
      expect(find.text('Wirtschaftsinformatik'), findsOneWidget);
      tester
          .widget<JStudiosV040Navigation>(find.byType(JStudiosV040Navigation))
          .onSelect(5);
      await tester.pumpAndSettle();
      SettingsEntry entry(String id) => tester
          .widget<SettingsBrowser>(find.byType(SettingsBrowser))
          .entries
          .singleWhere((e) => e.id == id);
      void count(int n) =>
          entry('excuses').controls
              .whereType<JStudiosSignatureSettings>()
              .single
              .onCount!(n);
      count(0);
      await tester.pumpAndSettle();
      await capture('settings');
      final before = entry('sync').summary;
      session.change(dirty: true);
      await tester.pumpAndSettle();
      expect(entry('sync').summary, 'Lokale Änderungen warten');
      session.change(enabled: false);
      await tester.pumpAndSettle();
      expect(entry('sync').summary, 'Synchronisation pausiert');
      session.change();
      session.markPending();
      count(8);
      await tester.pumpAndSettle();
      expect(entry('sync').summary, isNot(before));
      expect(entry('excuses').summary, contains('8/15'));
      await capture('pending');
      await tap(tester, 'appearance');
      await capture('appearance');
      await tap(tester, 'theme');
      await capture('theme');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'glass');
      await capture('glass');
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      await capture('glass-phone');
      if (mode != AppThemeMode.light) {
        tester.view.physicalSize = const Size(1440, 940);
        await tester.pumpAndSettle();
      }
      final context = tester.element(find.byType(JStudiosV040Navigation));
      LegalAcceptanceDialog.open(
        context,
        bundle: bundle(
          terms: 'Beispieltext für die synthetische Flutter-Vorschau. ' * 40,
        ),
        language: 'de',
        appearanceTheme: Theme.of(context),
      );
      await tester.pumpAndSettle();
      await capture('legal');
      await tester.tap(find.byKey(const ValueKey('legal-open-terms')));
      await tester.pumpAndSettle();
      await capture('reader');
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('legal-document-scroll')),
          )
          .controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('legal-ready-label')), findsOneWidget);
      await capture('reader-end');
      await tester.tap(find.byKey(const ValueKey('legal-document-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('legal-decline')));
      await tester.pumpAndSettle();
      final account = ProductAnalyticsAccount.fromJson({
        'email': 'alex@example.invalid',
        'oid': '11111111-1111-4111-8111-111111111111',
        'opens': 4,
        'installations': 1,
        'lastDay': 20800,
      });
      final device = ProductAnalyticsDevice.fromJson({
        'platform': 'windows',
        'device': 'Demo PC',
        'channel': 'windows',
        'build': 97,
        'lastDay': 20800,
        'counts': {
          for (final metric in ProductMetric.values)
            metric.name: metric == ProductMetric.opens ? 4 : 0,
        },
        'diagnostics': {
          'os': '26100',
          'architecture': 'x64',
          'cpu': 'Example CPU',
          'gpu': 'Example GPU',
          'ramMiB': 16384,
          'width': 1440,
          'height': 940,
          'screenWidth': 2560,
          'screenHeight': 1440,
          'scale100': 150,
          'hz': 120,
          'version': '1.1.1',
        },
      });
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ProductAnalyticsAccountsPanel(
                accounts: [account],
                load: (_) async => (name: 'Alex Beispiel', devices: [device]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('alex@example.invalid'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Technische Details'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Example CPU'), findsOneWidget);
      await capture('owner-panel');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
