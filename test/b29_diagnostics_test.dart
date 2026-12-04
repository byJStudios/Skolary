import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/diagnostics/diagnostics_app.dart';
import 'package:schul_manager_2/diagnostics/diagnostics_report.dart';
import 'package:schul_manager_2/diagnostics/diagnostics_runner.dart';
import 'package:schul_manager_2/main.dart' show jstudiosDiagnostics;
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';
import 'package:schul_manager_2/shared/design/glass_panel.dart';

void main() {
  test('Diagnostics is disabled in a normal build', () {
    expect(jstudiosDiagnostics, isFalse);
  });

  test('Report events are fixed typed metadata, never arbitrary text', () {
    final report = B29Report();
    report.event(
      const B29Event(
        B29Phase.sqlite,
        'isolated_sqlite_batch',
        B29Result.ok,
        8,
        15,
        100,
      ),
    );
    expect(report.events.single.toJson()['phase'], 'sqlite');
    expect(
      () => report.event(
        const B29Event(
          B29Phase.graphMock,
          'Bearer secret_token=https://private.invalid',
          B29Result.failed,
          2,
          20,
          1,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('Statistics distinguish UI/raster and unknown metrics', () {
    final report = B29Report()
      ..targetSeconds = 60
      ..completed = true;
    report.frames.addAll(const <B29Frame>[
      B29Frame(100, 5000, 6000),
      B29Frame(110, 12000, 19000),
      B29Frame(120, 25000, 40000),
    ]);
    final summary = report.summary();
    expect(summary['frame_count'], 3);
    expect(summary['over_60hz_budget_count'], 2);
    expect(summary['dart_heap_bytes'], isNull);
    expect(
      summary['frame_budget_source'],
      'assumed_60hz_not_device_refresh_rate',
    );
  });

  test('Export ZIP contains synthetic measurements only', () {
    final report = B29Report()
      ..runtime = 'profile'
      ..targetSeconds = 300;
    report.event(
      const B29Event(
        B29Phase.graphMock,
        'offline_mock_graph',
        B29Result.expectedFailure,
        5,
        100,
        1,
      ),
    );
    final zip = ZipDecoder().decodeBytes(report.toZip(), verify: true);
    final entries = zip.files.map((f) => f.name).toSet();
    expect(
      entries,
      containsAll(<String>{
        'summary.json',
        'environment.json',
        'frames.csv',
        'scenarios.csv',
        'memory.csv',
        'README_LIMITATIONS.md',
        'navigation.csv',
        'sqlite.csv',
        'graph_mock.csv',
        'exceptions.jsonl',
      }),
    );
    final summaryFile = zip.files.firstWhere((f) => f.name == 'summary.json');
    final summary = jsonDecode(
      utf8.decode(summaryFile.content as List<int>),
    ) as Map<String, dynamic>;
    expect(summary['simulated_graph'], isTrue);
    expect(summary['no_cloud_requests'], isTrue);
    expect(summary['device_refresh_hz'], isNull);
  });

  test('RSS sampling stays bounded and spans the entire run', () {
    final report = B29Report();
    for (var ms = 0; ms <= 300000; ms += 100) {
      report.sampleMemory(ms);
    }
    report.sampleMemory(300042, finalSample: true);
    expect(report.memory.length, lessThan(340));
    expect(report.memory.first.elapsedMs, 0);
    expect(report.memory.last.elapsedMs, 300042);
    expect(report.summary()['rss_last_elapsed_ms'], 300042);
  });

  test('Advanced report identifies widget mode and display metadata', () {
    final report = B29Report()
      ..realWidgets = true
      ..refreshHz = 120;
    expect(report.summary()['production_widget_harness'], isTrue);
    expect(report.summary()['synthetic_navigation'], isFalse);
    expect(report.summary()['device_refresh_hz'], 120);
  });

  test(
    'Rendering variant is explicitly tagged and normal default is reference',
    () {
      final report = B29Report();
      expect(report.summary()['rendering_variant'], 'reference');
      report.variant = JStudiosRenderingVariant.blurOff;
      expect(report.summary()['rendering_variant'], 'blurOff');
      expect(
        identical(
          JStudiosBlurFilters.forSigma(13),
          JStudiosBlurFilters.forSigma(13),
        ),
        isTrue,
      );
    },
  );

  testWidgets('Blur control changes only explicitly scoped surfaces', (
    tester,
  ) async {
    Widget app(JStudiosRenderingVariant variant) => MaterialApp(
      theme: ThemeData(scaffoldBackgroundColor: JStudiosV072Palette.black),
      home: JStudiosRenderingExperiment(
        variant: variant,
        child: const Scaffold(
          body: Column(
            children: [
              JStudiosV065GlassSurface(oled: true, child: Text('Glass')),
              JStudiosV072GlassPanel(blur: true, child: Text('Panel')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(JStudiosRenderingVariant.reference));
    expect(
      tester
          .widgetList<BackdropFilter>(find.byType(BackdropFilter))
          .map((w) => w.enabled),
      [true, true],
    );
    await tester.pumpWidget(app(JStudiosRenderingVariant.blurOff));
    expect(
      tester
          .widgetList<BackdropFilter>(find.byType(BackdropFilter))
          .map((w) => w.enabled),
      [false, false],
    );
    await tester.pumpWidget(app(JStudiosRenderingVariant.reference));
    expect(
      tester
          .widgetList<BackdropFilter>(find.byType(BackdropFilter))
          .map((w) => w.enabled),
      [true, true],
    );
  });

  test('Glass policy preserves navigation and skips only hidden content in production', () {
    const optimized = JStudiosRenderingVariant.optimizedGlass;
    expect(JStudiosGlassPolicy.navigationEnabled(optimized, true, 18), isTrue);
    expect(
      JStudiosGlassPolicy.navigationEnabled(
        JStudiosRenderingVariant.navigationOnly,
        true,
        18,
      ),
      isTrue,
    );
    expect(JStudiosGlassPolicy.navigationEnabled(optimized, true, 0), isFalse);
    expect(
      JStudiosGlassPolicy.contentEnabled(optimized, true, 13, opaque: true),
      isFalse,
    );
    expect(
      JStudiosGlassPolicy.contentEnabled(optimized, true, 13, opaque: false),
      isTrue,
    );
    expect(JStudiosGlassPolicy.contentSigma(optimized, 18), 13);
    expect(JStudiosGlassPolicy.contentSigma(optimized, 0), 0);
  });

  testWidgets(
    'Production defaults to optimized opaque panels but keeps glass surface',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(scaffoldBackgroundColor: JStudiosV072Palette.black),
          home: const Scaffold(
            body: Column(
              children: [
                JStudiosV065GlassSurface(oled: true, child: Text('Navigation')),
                JStudiosV072GlassPanel(blur: true, child: Text('Content')),
              ],
            ),
          ),
        ),
      );
      expect(
        tester
            .widgetList<BackdropFilter>(find.byType(BackdropFilter))
            .map((w) => w.enabled),
        [true, false],
      );
    },
  );

  testWidgets('Actual compact pill retains true blur in optimized production', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    Widget app(JStudiosRenderingVariant variant) => MaterialApp(
      home: JStudiosRenderingExperiment(
        variant: variant,
        child: JStudiosV040Navigation(
          titles: const [
            'Übersicht',
            'Noten',
            'Stundenplan',
            'Zeugnis',
            'Fächer',
            'Einstellungen',
          ],
          icons: const [
            Icons.dashboard,
            Icons.grade,
            Icons.calendar_month,
            Icons.description,
            Icons.book,
            Icons.settings,
          ],
          selectedIndex: 0,
          onSelect: (_) {},
          onProfileTap: () {},
          profileLabel: 'Profil',
          profileName: 'Test',
          moreLabel: 'Mehr',
          oled: true,
          reduceMotion: true,
          glassBlur: 18,
          content: const SizedBox.expand(),
        ),
      ),
    );
    final pill = find.byKey(const ValueKey('jstudios-bottom-pill'));
    final filter = find.ancestor(
      of: pill,
      matching: find.byType(BackdropFilter),
    );
    await tester.pumpWidget(app(JStudiosRenderingVariant.optimizedGlass));
    expect(filter, findsOneWidget);
    expect(tester.widget<BackdropFilter>(filter).enabled, isTrue);
    await tester.pumpWidget(app(JStudiosRenderingVariant.blurOff));
    expect(tester.widget<BackdropFilter>(filter).enabled, isFalse);
  });

  test('Timed phase allocation uses six bounded windows', () {
    expect(B29Runner.phaseAt(0, 300000), B29Phase.environment);
    expect(B29Runner.phaseAt(40000, 300000), B29Phase.navigation);
    expect(B29Runner.phaseAt(100000, 300000), B29Phase.rendering);
    expect(B29Runner.phaseAt(160000, 300000), B29Phase.sqlite);
    expect(B29Runner.phaseAt(210000, 300000), B29Phase.graphMock);
    expect(B29Runner.phaseAt(280000, 300000), B29Phase.mixed);
  });

  testWidgets('Standalone diagnostic UI has explicit safety banner', (
    tester,
  ) async {
    await tester.pumpWidget(const JStudiosDiagnosticsApp());
    expect(find.text('Full 5 Min'), findsOneWidget);
    expect(find.textContaining('synthetische Tests'), findsOneWidget);
    expect(find.byType(Scaffold), findsOneWidget);
  });
}
