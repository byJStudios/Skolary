import '../core/app_version.dart';

import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_settings.dart';
import '../core/app_strings.dart';
import '../core/microsoft_auth.dart';
import '../app/app_shell.dart' show SchulManagerApp;
import '../features/school/school_workspace.dart';
import '../features/dashboard/school_overview.dart';
import '../shared/design/adaptive_glass.dart';
import '../app/navigation/adaptive_navigation.dart';
import '../features/timetable/calendar_page.dart';
import 'diagnostics_runner.dart';

/// Standalone, opt-in development harness. It NEVER mounts JStudiosAccessGate,
/// signs into Entra or opens an account-scoped production repository.
class JStudiosDiagnosticsApp extends StatelessWidget {
  const JStudiosDiagnosticsApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'JStudios Diagnostics b${JStudiosAppVersion.build}',
    debugShowCheckedModeBanner: false,
    locale: const Locale('de'),
    supportedLocales: const [Locale('de'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorSchemeSeed: const Color(0xFF65B8F5),
      scaffoldBackgroundColor: const Color(0xFF080D16),
    ),
    home: const B29DiagnosticsHome(),
  );
}

class B29DiagnosticsHome extends StatefulWidget {
  const B29DiagnosticsHome({super.key});

  @override
  State<B29DiagnosticsHome> createState() => _B29DiagnosticsHomeState();
}

class _B29DiagnosticsHomeState extends State<B29DiagnosticsHome>
    with WidgetsBindingObserver {
  late final B29Runner _runner;
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _railCollapsed = ValueNotifier<bool>(false);
  B29Scene _scene = B29Scene.overview;
  bool _exporting = false;
  bool _realWidgets = false;
  JStudiosRenderingVariant _variant = JStudiosRenderingVariant.reference;
  Widget? _cachedScene;
  B29Scene? _cachedSceneId;
  final GlobalKey _sceneRoot = GlobalKey();
  AppSettingsController? _sceneSettings;
  ThemeData? _sceneTheme;
  static const _sceneUser = MicrosoftUser(
    id: 'b30_scene_user',
    tenantId: 'b30_scene_tenant',
    email: 'diagnostics@example.invalid',
    displayName: 'Synthetic Test',
  );
  String _deviceProfile = 'unknown';
  String? _exportStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _runner = B29Runner(onScene: _showScene)..addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _showScene(B29Scene scene) async {
    if (!mounted || _runner.cancelling) return;
    final activation = Stopwatch()..start();
    setState(() => _scene = scene);
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 3),
    );
    activation.stop();
    if (_realWidgets) {
      _runner.recordSceneTiming('activation', activation.elapsedMilliseconds);
      if (!mounted || _runner.cancelling) return;
      // Open the real overlay rail on the glass scene; close on timetable.
      if (scene == B29Scene.glass || scene == B29Scene.timetable) {
        _railCollapsed.value = scene != B29Scene.glass;
      }
    }
    if (!mounted) return;
    if (_realWidgets) {
      // Allow actual asynchronous loads and paint work to run before switching.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted || _runner.cancelling) return;
      final root = _sceneRoot.currentContext;
      ScrollPosition? target;
      void visit(Element element) {
        if (target != null) return;
        if (element is StatefulElement && element.state is ScrollableState) {
          final position = (element.state as ScrollableState).position;
          if (position.axis == Axis.vertical &&
              position.hasContentDimensions &&
              position.maxScrollExtent > 0) {
            target = position;
            return;
          }
        }
        element.visitChildElements(visit);
      }

      root?.visitChildElements(visit);
      final position = target;
      if (position != null) {
        final scrolling = Stopwatch()..start();
        // Alternate actual travel direction, including retained-calendar mode.
        final end = position.pixels < position.maxScrollExtent / 2
            ? position.maxScrollExtent
            : position.minScrollExtent;
        await position
            .animateTo(
              end,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOutCubic,
            )
            .timeout(const Duration(seconds: 2));
        scrolling.stop();
        _runner.recordSceneTiming('scroll', scrolling.elapsedMilliseconds);
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      return;
    }
    if (!_scroll.hasClients) return;
    if (scene == B29Scene.glass || scene == B29Scene.timetable) {
      final extent = _scroll.position.maxScrollExtent;
      if (extent > 0) {
        await _scroll
            .animateTo(
              _scroll.offset < extent / 2 ? extent : 0,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeInOutCubic,
            )
            .timeout(const Duration(seconds: 3));
      }
    }
  }

  Future<void> _start(int seconds) async {
    if (_runner.running) return;
    setState(() {
      _exportStatus = null;
      _scene = B29Scene.overview;
      _cachedScene = null;
      _cachedSceneId = null;
    });
    final view = View.of(context);
    final size = view.physicalSize;
    final hz = view.display.refreshRate;
    final folds = MediaQuery.of(context).displayFeatures
        .where(
          (feature) =>
              feature.type == DisplayFeatureType.fold ||
              feature.type == DisplayFeatureType.hinge,
        )
        .length;
    final oldError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (_runner.running) {
        _runner.report.frameworkErrors++;
        // Avoid setState while Flutter is reporting a build/layout error.
        Future<void>.microtask(_runner.stop);
      }
      oldError?.call(details);
    };
    try {
      await _runner.run(
        duration: Duration(seconds: seconds),
        deviceProfile: _deviceProfile,
        realWidgets: _realWidgets,
        refreshHz: hz.isFinite && hz > 0 ? hz : null,
        physicalWidth: size.width.round(),
        physicalHeight: size.height.round(),
        devicePixelRatio: view.devicePixelRatio,
        foldFeatures: folds,
        variant: _variant,
      );
    } catch (_) {
      // No dynamic exception content on screen or in the report.
      if (mounted) {
        setState(() => _exportStatus = 'Diagnoselauf fehlgeschlagen.');
      }
    } finally {
      FlutterError.onError = oldError;
      _cachedScene = null;
      _cachedSceneId = null;
    }
  }

  Future<void> _export() async {
    if (_runner.running || _exporting) return;
    setState(() {
      _exporting = true;
      _exportStatus = null;
    });
    try {
      final saved = await _runner.report.exportZip();
      if (mounted) {
        setState(
          () => _exportStatus = saved
              ? 'ZIP-Export gestartet. Datei speichern und hier hochladen.'
              : 'Export abgebrochen.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _exportStatus = 'Speichern nicht unterstützt oder fehlgeschlagen. Plattform-Dateidialog prüfen.',
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _runner.stop(); // Never continue stress work in the background.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _runner.removeListener(_onChanged);
    _runner.dispose();
    _scroll.dispose();
    _railCollapsed.dispose();
    _sceneSettings?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final report = _runner.report;
    if (_runner.running && _realWidgets) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            'Produktions-Widgets · ${_runner.phase.name} · ${_runner.progressSeconds}s',
          ),
          actions: [
            TextButton(onPressed: _runner.stop, child: const Text('Stop')),
          ],
        ),
        body: SafeArea(child: _productionScene()),
      );
    }
    // Percentile sorting during a run would contaminate frame benchmarks.
    final metrics = _runner.running ? <String, Object?>{} : report.summary();
    final p95 = metrics['raster_p95_ms'];
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'JStudios Diagnostics · b${JStudiosAppVersion.build}',
        ),
        actions: const <Widget>[
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(child: Text('TESTDATEN · OFFLINE')),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1050),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                _statusBanner(),
                const SizedBox(height: 14),
                DropdownButton<String>(
                  value: _deviceProfile,
                  isExpanded: true,
                  onChanged: _runner.running
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() => _deviceProfile = value);
                          }
                        },
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem(
                      value: 'unknown',
                      child: Text('Gerät: nicht zugeordnet'),
                    ),
                    DropdownMenuItem(
                      value: 'galaxy_s25_ultra',
                      child: Text('Galaxy S25 Ultra · Snapdragon 8 Elite'),
                    ),
                    DropdownMenuItem(
                      value: 'galaxy_z_fold6',
                      child: Text('Galaxy Z Fold6 · Snapdragon 8 Gen 3'),
                    ),
                    DropdownMenuItem(
                      value: 'galaxy_tab_s8_ultra',
                      child: Text('Galaxy Tab S8 Ultra · Snapdragon 8 Gen 1'),
                    ),
                    DropdownMenuItem(
                      value: 'asus_zenbook_14_oled',
                      child: Text('ASUS Zenbook 14 OLED · Ryzen AI 7 350'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Echte Produktions-Widgets'),
                  subtitle: const Text(
                    'Isolierte Testdaten; kein Login und keine echte Cloud.',
                  ),
                  value: _realWidgets,
                  onChanged: _runner.running
                      ? null
                      : (value) => setState(() => _realWidgets = value),
                ),
                if (_realWidgets)
                  DropdownButton<JStudiosRenderingVariant>(
                    isExpanded: true,
                    value: _variant,
                    onChanged: _runner.running
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _variant = value);
                            }
                          },
                    items: const [
                      DropdownMenuItem(
                        value: JStudiosRenderingVariant.reference,
                        child: Text('A · Referenz'),
                      ),
                      DropdownMenuItem(
                        value: JStudiosRenderingVariant.navigationOnly,
                        child: Text('B · Nur Navigation mit Blur'),
                      ),
                      DropdownMenuItem(
                        value: JStudiosRenderingVariant.optimizedGlass,
                        child: Text('C · Optimiertes Glas (Production)'),
                      ),
                      DropdownMenuItem(
                        value: JStudiosRenderingVariant.balancedGlass,
                        child: Text('D · Reduzierter Inhalts-Blur'),
                      ),
                      DropdownMenuItem(
                        value: JStudiosRenderingVariant.blurOff,
                        child: Text('E · Blur aus (nur Kontrolle)'),
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: _runner.running ? null : () => _start(300),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Full 5 Min'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _runner.running ? null : () => _start(60),
                      icon: const Icon(Icons.bolt_rounded),
                      label: const Text('Quick 60 s'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _runner.running ? _runner.stop : null,
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('Stop'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          !_runner.running &&
                              !_exporting &&
                              report.targetSeconds > 0
                          ? _export
                          : null,
                      icon: const Icon(Icons.file_download_outlined),
                      label: const Text('Diagnose-ZIP exportieren'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: report.targetSeconds == 0
                      ? 0
                      : (_runner.progressSeconds / report.targetSeconds).clamp(
                          0.0,
                          1.0,
                        ),
                  minHeight: 9,
                  borderRadius: BorderRadius.circular(20),
                ),
                const SizedBox(height: 10),
                Text(
                  'Phase: ${_runner.phase.name} · '
                  '${_runner.progressSeconds}/${report.targetSeconds} s · '
                  '${report.frames.length} Frames · '
                  '${report.events.length} Events',
                ),
                if (_exportStatus != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_exportStatus!),
                  ),
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _metric('UI P95', metrics['ui_p95_ms'], 'ms'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: _metric('Raster P95', p95, 'ms')),
                    if (width >= 520) ...<Widget>[
                      const SizedBox(width: 10),
                      Expanded(
                        child: _metric(
                          'RSS',
                          report.memory.isEmpty ||
                                  report.memory.last.rssBytes == null
                              ? null
                              : (report.memory.last.rssBytes! / (1024 * 1024))
                                    .toStringAsFixed(1),
                          'MiB',
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  'Synthetischer Render-/Navigationsbereich',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'Repräsentative Last ohne echte Schuldaten. '
                  'Optional echte Produktions-Widgets mit isolierten Testdaten messen.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                SizedBox(height: 300, child: _syntheticScene()),
                const SizedBox(height: 18),
                Text(
                  'Betriebsart: ${kDebugMode
                      ? 'DEBUG (kein Benchmark)'
                      : kProfileMode
                      ? 'PROFILE'
                      : 'AOT RELEASE'} · '
                  'Kein Microsoft-Login · Keine Cloud-Anfragen · '
                  '60-Hz-Budget nur als Annahme.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusBanner() {
    final report = _runner.report;
    final text = _runner.running
        ? _runner.cancelling
              ? 'Abbruch wird durchgeführt …'
              : 'Diagnose aktiv · Keine Echtkonten oder produktiven Datenbanken'
        : report.targetSeconds == 0
        ? 'Bereit: ausschließlich synthetische Tests starten.'
        : report.completed
        ? 'Lauf abgeschlossen · ZIP exportieren.'
        : 'Lauf abgebrochen oder unvollständig · Kein PASS.';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF142A3F),
        border: Border.all(color: const Color(0xFF4D89AE)),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: Text(text)),
    );
  }

  Widget _metric(String label, Object? value, String suffix) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      color: const Color(0xFF172335),
    ),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: const TextStyle(fontSize: 12)),
          Text(
            value == null ? 'n/a' : '$value $suffix',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    ),
  );

  Widget _productionScene() {
    final repo = _runner.sceneRepository;
    if (repo == null || !_runner.sceneReady || _runner.cancelling) {
      return const Center(child: CircularProgressIndicator());
    }
    final settings = _sceneSettings ??= AppSettingsController(
      storageScope: 'b32_diagnostics_only',
    )..language = 'de';
    final theme = _sceneTheme ??= SchulManagerApp(settings: settings)
        .buildDiagnosticsOledTheme();
    // Keep the identical widget object across instrumentation-only updates.
    // New runs and real scene switches still create the required widget.
    if (_cachedSceneId != _scene || _cachedScene == null) {
      _cachedSceneId = _scene;
      _cachedScene = switch (_scene) {
        B29Scene.overview => JStudiosV060Overview(
          user: _sceneUser,
          settings: settings,
          repository: repo,
        ),
        B29Scene.subjects ||
        B29Scene.grades ||
        B29Scene.settings => JStudiosV050SchoolWorkspace(
          index: _scene == B29Scene.subjects
              ? 4
              : _scene == B29Scene.grades
              ? 1
              : 3,
          user: _sceneUser,
          settings: settings,
          texts: const AppStrings('de'),
          repository: repo,
        ),
        B29Scene.timetable || B29Scene.glass => JStudiosV070Calendar(
          user: _sceneUser,
          settings: settings,
          repository: repo,
          initialDate: DateTime(2026, 11, 23),
        ),
      };
    }
    final selected = switch (_scene) {
      B29Scene.overview => 0,
      B29Scene.grades => 1,
      B29Scene.timetable || B29Scene.glass => 2,
      B29Scene.settings => 3,
      B29Scene.subjects => 4,
    };
    // Real adaptive shell, with callbacks inert and isolated test modules.
    // The outer diagnostic toolbar remains available for Stop.
    final content = JStudiosV040Navigation(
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
      selectedIndex: selected,
      onSelect: (_) {},
      onProfileTap: () {},
      profileLabel: 'Testprofil',
      profileName: 'Diagnostics',
      moreLabel: 'Mehr',
      oled: true,
      glassEnabled: settings.glassEnabled,
      glassOpacity: settings.glassOpacity,
      glassBlur: settings.glassBlur,
      railCollapseController: _railCollapsed,
      content: KeyedSubtree(key: ValueKey(selected), child: _cachedScene!),
    );
    // No edits, settings writes, profile actions, or account requests are exposed.
    return AbsorbPointer(
      child: SizedBox.expand(
        key: _sceneRoot,
        child: Theme(
          data: theme,
          child: JStudiosRenderingExperiment(variant: _variant, child: content),
        ),
      ),
    );
  }

  Widget _syntheticScene() {
    return Stack(
      children: <Widget>[
        DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: <Color>[
                Color(0xFF103152),
                Color(0xFF2A194A),
                Color(0xFF0B2527),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: SizedBox.expand(
            child: ListView.builder(
              key: ValueKey<B29Scene>(_scene),
              controller: _scroll,
              itemCount: 32,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.all(5),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: index.isEven
                        ? const Color(0x552B8DA4)
                        : const Color(0x557F4EA8),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(9),
                    child: Text(
                      '${_scene.name.toUpperCase()} · '
                      'synthetic cell ${index + 1}',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x773B5168),
                    border: Border.all(color: const Color(0x777BCBE6)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Text('GLASS  ·  ${_scene.name}'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
