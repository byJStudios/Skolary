import '../core/app_version.dart';
import '../core/save_document.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show FrameTiming;

import 'package:archive/archive.dart';
import 'package:flutter/scheduler.dart';

import '../shared/design/adaptive_glass.dart';

/// Only enum identifiers and numeric values enter diagnostics. No arbitrary
/// application text, HTTP request, Microsoft identity or exception is logged.
enum B29Phase { environment, navigation, rendering, sqlite, graphMock, mixed }

enum B29Result { ok, expectedFailure, failed, cancelled, unavailable }

class B29Event {
  const B29Event(
    this.phase,
    this.operation,
    this.result,
    this.elapsedMs,
    this.elapsedFromStartMs,
    this.count,
  );

  final B29Phase phase;
  final String operation; // A fixed identifier controlled by the runner.
  final B29Result result;
  final int elapsedMs;
  final int elapsedFromStartMs;
  final int count;

  Map<String, Object> toJson() => <String, Object>{
    'phase': phase.name,
    'operation': operation,
    'result': result.name,
    'duration_ms': elapsedMs,
    'since_start_ms': elapsedFromStartMs,
    'count': count,
  };
}

class B29Frame {
  const B29Frame(
    this.elapsedMs,
    this.uiUs,
    this.rasterUs, {
    this.phase = B29Phase.environment,
    this.totalUs = 0,
    this.scene = 'unknown',
  });
  final B29Phase phase;
  final int elapsedMs;
  final int uiUs;
  final int rasterUs;
  final int totalUs;
  final String scene;
  int get maxUs => uiUs > rasterUs ? uiUs : rasterUs;
}

class B29Memory {
  const B29Memory(this.elapsedMs, this.rssBytes);
  final int elapsedMs;
  final int? rssBytes;
}

class B29Report {
  static const int maxFrames = 240000;
  static const int maxEvents = 20000;
  static const int maxMemory = 1802;
  static const int frameBudgetUs = 16667; // Assumed 60 Hz, not measured.

  final List<B29Frame> frames = <B29Frame>[];
  final List<B29Event> events = <B29Event>[];
  final List<B29Memory> memory = <B29Memory>[];
  int droppedFrames = 0;
  int droppedEvents = 0;
  int targetSeconds = 0;
  int elapsedSeconds = 0;
  bool completed = false;
  bool aborted = false;
  String runtime = 'unknown';
  String deviceProfile = 'unknown';
  bool realWidgets = false;
  JStudiosRenderingVariant variant = JStudiosRenderingVariant.reference;
  double? refreshHz;
  int? physicalWidth;
  int? physicalHeight;
  double? devicePixelRatio;
  int? foldFeatures;
  int frameworkErrors = 0;
  int? lastMemoryMs;

  void addFrames(
    List<FrameTiming> values,
    int elapsedMs,
    B29Phase phase, {
    String scene = 'unknown',
  }) {
    for (final item in values) {
      if (frames.length >= maxFrames) {
        droppedFrames++;
        continue;
      }
      frames.add(
        B29Frame(
          elapsedMs,
          item.buildDuration.inMicroseconds,
          item.rasterDuration.inMicroseconds,
          phase: phase,
          scene: scene,
          totalUs: item.totalSpan.inMicroseconds,
        ),
      );
    }
  }

  void event(B29Event event) {
    if (events.length >= maxEvents) {
      droppedEvents++;
      return;
    }
    // Deny dynamic operation names; only opaque, non-personal labels.
    if (!RegExp(r'^[a-z][a-z0-9_]{0,45}$').hasMatch(event.operation)) {
      throw ArgumentError('Unsafe diagnostic event operation');
    }
    events.add(event);
  }

  void sampleMemory(int elapsedMs, {bool finalSample = false}) {
    if (memory.length >= maxMemory) return;
    final previous = lastMemoryMs;
    if (previous != null &&
        (elapsedMs <= previous ||
            (!finalSample && elapsedMs - previous < 900))) {
      return;
    }
    lastMemoryMs = elapsedMs;
    int? value;
    try {
      final rss = ProcessInfo.currentRss;
      if (rss > 0) value = rss;
    } catch (_) {
      // Memory unavailable; never fabricate a measurement.
    }
    memory.add(B29Memory(elapsedMs, value));
  }

  static double? percentile(Iterable<int> values, int p) {
    final data = values.toList()..sort();
    if (data.isEmpty) return null;
    final index = (p / 100 * (data.length - 1)).round();
    return data[index] / 1000;
  }

  Map<String, Object?> summary() {
    final ui = frames.map((f) => f.uiUs);
    final raster = frames.map((f) => f.rasterUs);
    return <String, Object?>{
      'schema': 'jstudios.b32.diagnostics.4',
      'app_version': JStudiosAppVersion.packageVersion,
      'mode': runtime,
      'device_profile': deviceProfile,
      'simulated_graph': true,
      'synthetic_navigation': !realWidgets,
      'production_widget_harness': realWidgets,
      'rendering_variant': variant.name,
      'navigation_shell': realWidgets
          ? 'v040_adaptive_inert_callbacks'
          : 'synthetic',
      'configured_navigation_blur_sigma': realWidgets ? 18.0 : null,
      'rail_overlay_exercised_when_layout_allows': realWidgets,
      'production_glass_policy': 'skip_opaque_content_keep_navigation',
      'scene_assignment': 'callback_arrival_approximate',
      'framework_error_count': frameworkErrors,
      'over_120hz_budget_count': frames.where((f) => f.maxUs > 8333).length,
      'total_span_p95_ms': percentile(frames.map((f) => f.totalUs), 95),
      'rss_samples': memory.length,
      'rss_last_elapsed_ms': lastMemoryMs,
      'synthetic_sqlite': true,
      'no_cloud_requests': true,
      'target_seconds': targetSeconds,
      'elapsed_seconds': elapsedSeconds,
      'completed': completed,
      'aborted': aborted,
      'frame_budget_us': frameBudgetUs,
      'frame_budget_source': 'assumed_60hz_not_device_refresh_rate',
      'frame_count': frames.length,
      'frame_phase_assignment': 'callback_arrival_approximate',
      'phase_percentiles': <String, Object?>{
        for (final phase in B29Phase.values)
          phase.name: <String, Object?>{
            'frames': frames.where((f) => f.phase == phase).length,
            'ui_p95_ms': percentile(
              frames.where((f) => f.phase == phase).map((f) => f.uiUs),
              95,
            ),
            'raster_p95_ms': percentile(
              frames.where((f) => f.phase == phase).map((f) => f.rasterUs),
              95,
            ),
          },
      },
      'dropped_frames': droppedFrames,
      'dropped_events': droppedEvents,
      'ui_p50_ms': percentile(ui, 50),
      'ui_p95_ms': percentile(ui, 95),
      'ui_p99_ms': percentile(ui, 99),
      'raster_p50_ms': percentile(raster, 50),
      'raster_p95_ms': percentile(raster, 95),
      'raster_p99_ms': percentile(raster, 99),
      'over_60hz_budget_count': frames
          .where((f) => f.maxUs > frameBudgetUs)
          .length,
      'events_count': events.length,
      'last_rss_bytes': memory.isEmpty ? null : memory.last.rssBytes,
      'dart_heap_bytes': null,
      'device_refresh_hz': refreshHz,
      'physical_width': physicalWidth,
      'physical_height': physicalHeight,
      'device_pixel_ratio': devicePixelRatio,
      'fold_feature_count': foldFeatures,
      'thermal_state': null,
    };
  }

  static String _csv(Iterable<List<Object?>> rows) => rows
      .map((row) => row.map((value) => value?.toString() ?? '').join(','))
      .join('\n');

  Uint8List toZip() {
    final archive = Archive();
    void add(String name, String data) {
      archive.addFile(ArchiveFile.string(name, '$data\n'));
    }

    add('summary.json', const JsonEncoder.withIndent('  ').convert(summary()));
    add(
      'environment.json',
      jsonEncode(<String, Object?>{
        'selected_device_profile': deviceProfile,
        'platform': Platform.isAndroid
            ? 'android'
            : Platform.isWindows
            ? 'windows'
            : 'other',
        'profile_mode': runtime == 'profile',
        'device_identifier': null,
        'user_identifier': null,
      }),
    );
    add(
      'frames.csv',
      _csv(<List<Object?>>[
        <Object?>[
          'frame_index',
          'phase_at_callback',
          'elapsed_ms',
          'ui_us',
          'raster_us',
          'total_span_us',
          'over_assumed_60hz_budget',
          'scene_at_callback',
        ],
        ...frames.asMap().entries.map(
          (entry) => <Object?>[
            entry.key,
            entry.value.phase.name,
            entry.value.elapsedMs,
            entry.value.uiUs,
            entry.value.rasterUs,
            entry.value.totalUs,
            entry.value.maxUs > frameBudgetUs ? 1 : 0,
            entry.value.scene,
          ],
        ),
      ]),
    );
    add(
      'scenarios.csv',
      _csv(<List<Object?>>[
        <Object?>[
          'phase',
          'operation',
          'result',
          'duration_ms',
          'elapsed_ms',
          'count',
        ],
        ...events.map(
          (e) => <Object?>[
            e.phase.name,
            e.operation,
            e.result.name,
            e.elapsedMs,
            e.elapsedFromStartMs,
            e.count,
          ],
        ),
      ]),
    );
    add(
      'memory.csv',
      _csv(<List<Object?>>[
        <Object?>['elapsed_ms', 'process_rss_bytes'],
        ...memory.map((m) => <Object?>[m.elapsedMs, m.rssBytes]),
      ]),
    );
    for (final phase in <B29Phase>[
      B29Phase.navigation,
      B29Phase.sqlite,
      B29Phase.graphMock,
    ]) {
      final name = phase == B29Phase.navigation
          ? 'navigation.csv'
          : phase == B29Phase.sqlite
          ? 'sqlite.csv'
          : 'graph_mock.csv';
      add(
        name,
        _csv(<List<Object?>>[
          <Object?>[
            'operation',
            'result',
            'duration_ms',
            'since_start_ms',
            'count',
          ],
          ...events
              .where((e) => e.phase == phase)
              .map(
                (e) => <Object?>[
                  e.operation,
                  e.result.name,
                  e.elapsedMs,
                  e.elapsedFromStartMs,
                  e.count,
                ],
              ),
        ]),
      );
    }
    add(
      'exceptions.jsonl',
      events
          .where((e) => e.result == B29Result.failed)
          .map(
            (e) => jsonEncode(<String, Object>{
              'code': 'scenario_failed',
              'phase': e.phase.name,
              'operation': e.operation,
              'since_start_ms': e.elapsedFromStartMs,
            }),
          )
          .join('\n'),
    );
    add(
      'README_LIMITATIONS.md',
      '''# JStudios b${JStudiosAppVersion.build} Diagnostics

All school database changes are synthetic and occur under an owned temporary
root. All Graph operations use MockClient and never reach the network.
The synthetic mode retains b29-style scenes. Production-widget mode mounts
actual overview, subject, grade, report and calendar widgets with an injected
isolated repository and actual adaptive navigation shell with inert callbacks.
A separate diagnostic toolbar remains visible. Authentication, profile actions and sync are not mounted.
The glass scene opens the real rail when the layout supports it; compact layouts use the actual bottom pill.
The benchmark alternates legacy and atomic SQLite writes (same DB, increasing row count);
compare full 24-write batches in scenarios.csv, not reads. No real records.
A/B mode and UI update cadence differ from b29; compare with this caveat.
Widget errors caught internally may not be counted as framework errors.
Frame timing comes from Flutter SchedulerBinding. Phase attribution is
approximate (callback receipt time). Measured durations include
instrumentation overhead. A 60 Hz budget is ASSUMED, not detected. For 120 Hz,
recalculate budget as 8333 us. Debug is NOT a performance benchmark.
RSS is sampled approximately once per second and at run completion.
Display metrics describe the initial view, not actual presentation cadence.
Rendering variants are manual, separate runs of the same harness; compare the
same device, viewport, mode, thermal conditions and workload. Blur-off is a
control affecting scoped content and navigation filters, not a production setting.
B disables decorative content blur; C skips it only behind opaque surfaces.
They may be equivalent for fully opaque test content. D scales content sigma
only. All variants preserve navigation blur except E. Profile dialogs not exercised.
Scene assignment is callback-based, not engine-timestamp attribution.
Scene activation timing is first-frame readiness, NOT asynchronous data readiness.
Scroll timing includes the prescribed animation, not just processing overhead.
Only process RSS is sampled where the platform supports ProcessInfo.currentRss;
Dart heap, OS GPU, CPU and battery/thermal data are UNAVAILABLE.
An incomplete or cancelled run is not a pass. No automatic telemetry exists.
''',
    );
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Future<bool> exportZip() async {
    final name =
        'JStudios_b${JStudiosAppVersion.build}_Diagnostics_${DateTime.now().toUtc().millisecondsSinceEpoch}.zip';
    return saveDocument(
      bytes: toZip(),
      name: name,
      mimeType: 'application/zip',
      extension: 'zip',
      label: 'ZIP diagnostics report',
    );
  }
}
