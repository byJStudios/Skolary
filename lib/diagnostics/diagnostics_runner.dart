import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../data/sync/graph_client.dart';
import '../domain/sync/snapshot_protocol.dart';
import '../data/school_repository.dart';
import 'diagnostics_report.dart';
import '../shared/design/adaptive_glass.dart';

enum B29Scene { overview, subjects, timetable, glass, grades, settings }

class B29Runner extends ChangeNotifier {
  B29Runner({this.onScene});

  final Future<void> Function(B29Scene)? onScene;
  static const deviceProfiles = <String>{
    'unknown',
    'galaxy_s25_ultra',
    'galaxy_z_fold6',
    'galaxy_tab_s8_ultra',
    'asus_zenbook_14_oled',
  };
  static const mockOperations = <String>[
    'mock_etag_304',
    'mock_unauthorized_401',
    'mock_conflict_409',
    'mock_precondition_412',
    'mock_timeout',
    'mock_socket_abort',
  ];
  final Stopwatch _timer = Stopwatch();
  B29Report report = B29Report();
  bool running = false;
  bool cancelling = false;
  int progressSeconds = 0;
  B29Phase phase = B29Phase.environment;
  B29Scene currentScene = B29Scene.overview;
  int _sequence = 0;
  int _subjectCount = 0;
  Directory? _root;
  String? _marker;
  JStudiosSchoolRepository? _repository;
  JStudiosSchoolRepository? sceneRepository;
  bool _disposed = false;
  bool sceneReady = false;
  bool _atomicLast = false;
  int? _lastNotifyMs;
  Timer? _pulse;

  static const _scenes = B29Scene.values;
  static const _weights = <int>[30, 45, 60, 45, 60, 60];

  void stop() {
    if (!running) return;
    cancelling = true;
    _notify();
  }

  void _onFrames(List<FrameTiming> batch) {
    if (running) {
      report.addFrames(
        batch,
        _timer.elapsedMilliseconds,
        phase,
        scene: currentScene.name,
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _tick() {
    progressSeconds = _timer.elapsed.inSeconds;
    report.elapsedSeconds = progressSeconds;
    report.sampleMemory(_timer.elapsedMilliseconds);
    final now = _timer.elapsedMilliseconds;
    if (_lastNotifyMs == null || now - _lastNotifyMs! >= 1000) {
      _lastNotifyMs = now;
      _notify();
    }
  }

  /// No real school account, production repository or Graph transport is used.
  Future<B29Report> run({
    Duration duration = const Duration(minutes: 5),
    String deviceProfile = 'unknown',
    bool realWidgets = false,
    double? refreshHz,
    int? physicalWidth,
    int? physicalHeight,
    double? devicePixelRatio,
    int? foldFeatures,
    JStudiosRenderingVariant variant = JStudiosRenderingVariant.reference,
  }) async {
    if (running) throw StateError('Diagnostics already running');
    if (duration < const Duration(seconds: 1) ||
        duration > const Duration(minutes: 30)) {
      throw ArgumentError.value(duration, 'duration');
    }
    if (!deviceProfiles.contains(deviceProfile)) {
      throw ArgumentError('Unknown device preset');
    }
    report = B29Report()
      ..deviceProfile = deviceProfile
      ..realWidgets = realWidgets
      ..variant = realWidgets ? variant : JStudiosRenderingVariant.reference
      ..refreshHz = refreshHz
      ..physicalWidth = physicalWidth
      ..physicalHeight = physicalHeight
      ..devicePixelRatio = devicePixelRatio
      ..foldFeatures = foldFeatures
      ..targetSeconds = duration.inSeconds
      ..runtime = kDebugMode
          ? 'debug'
          : kProfileMode
          ? 'profile'
          : 'release_aot';
    cancelling = false;
    running = true;
    progressSeconds = 0;
    _sequence = 0;
    currentScene = B29Scene.overview;
    _subjectCount = 0;
    _atomicLast = false;
    sceneReady = false;
    _lastNotifyMs = null;
    phase = B29Phase.environment;
    _timer
      ..reset()
      ..start();
    _notify();
    try {
      if (realWidgets) {
        await _prepareSceneRepository();
        sceneReady = !cancelling;
        _notify();
      }
      _timer.reset();
      report.sampleMemory(0);
      SchedulerBinding.instance.addTimingsCallback(_onFrames);
      _pulse = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
      report.event(
        B29Event(
          B29Phase.environment,
          'startup_snapshot',
          B29Result.ok,
          0,
          0,
          1,
        ),
      );
      final totalMs = duration.inMilliseconds;
      while (!cancelling && _timer.elapsedMilliseconds < totalMs) {
        final current = _timer.elapsedMilliseconds;
        phase = phaseAt(current, totalMs);
        final watch = Stopwatch()..start();
        var result = B29Result.ok;
        var count = 1;
        var op = _operationFor(phase);
        try {
          switch (phase) {
            case B29Phase.environment:
              await SchedulerBinding.instance.endOfFrame.timeout(
                const Duration(seconds: 3),
              );
              break;
            case B29Phase.navigation:
              final scene = _scenes[_sequence % _scenes.length];
              if (realWidgets) op = _realSceneOperation(scene);
              await _activate(scene);
              await SchedulerBinding.instance.endOfFrame.timeout(
                const Duration(seconds: 3),
              );
              break;
            case B29Phase.rendering:
              final renderScene = _sequence.isEven
                  ? B29Scene.glass
                  : B29Scene.timetable;
              if (realWidgets) op = _realSceneOperation(renderScene);
              await _activate(renderScene);
              await SchedulerBinding.instance.endOfFrame.timeout(
                const Duration(seconds: 3),
              );
              break;
            case B29Phase.sqlite:
              count = await _sqliteBatch();
              op = _sqliteOperation(count);
              break;
            case B29Phase.graphMock:
              op = mockOperations[_sequence % mockOperations.length];
              result = await _graphCase();
              break;
            case B29Phase.mixed:
              await _activate(_scenes[_sequence % _scenes.length]);
              if (_sequence.isEven) {
                count = await _sqliteBatch();
                op = _sqliteOperation(count);
              } else {
                op = mockOperations[_sequence % mockOperations.length];
                result = await _graphCase();
              }
              break;
          }
        } catch (_) {
          // Exception messages, stack traces and paths are never exported.
          result = B29Result.failed;
          cancelling = true; // fail closed on a scenario failure
        }
        watch.stop();
        if (result == B29Result.failed) cancelling = true;
        report.event(
          B29Event(
            phase,
            op,
            result,
            watch.elapsedMilliseconds,
            _timer.elapsedMilliseconds,
            count,
          ),
        );
        _sequence++;
        if (!cancelling) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
      }
      report.completed = !cancelling && report.frameworkErrors == 0;
      report.aborted = cancelling || report.frameworkErrors != 0;
    } catch (_) {
      report.event(
        B29Event(
          phase,
          'runner_failed',
          B29Result.failed,
          0,
          _timer.elapsedMilliseconds,
          0,
        ),
      );
      report.completed = false;
      report.aborted = true;
    } finally {
      _pulse?.cancel();
      _pulse = null;
      SchedulerBinding.instance.removeTimingsCallback(_onFrames);
      _timer.stop();
      report.sampleMemory(_timer.elapsedMilliseconds, finalSample: true);
      report.elapsedSeconds = _timer.elapsed.inSeconds;
      progressSeconds = report.elapsedSeconds;
      sceneReady = false;
      _notify();
      try {
        await _cleanupOwnedSandbox();
      } catch (_) {
        report.event(
          B29Event(
            B29Phase.sqlite,
            'cleanup_failed',
            B29Result.failed,
            0,
            _timer.elapsedMilliseconds,
            0,
          ),
        );
        report.completed = false;
        report.aborted = true;
      }
      if (report.frameworkErrors != 0) {
        report.completed = false;
        report.aborted = true;
      }
      running = false;
      _notify();
    }
    return report;
  }

  Future<void> _activate(B29Scene scene) async {
    currentScene = scene;
    await onScene?.call(scene);
  }

  void recordSceneTiming(String kind, int durationMs) {
    if (!running || cancelling) {
      return;
    }
    if (kind != 'activation' && kind != 'scroll') {
      throw ArgumentError('Unknown scene timing');
    }
    report.event(
      B29Event(
        phase,
        '${kind}_${currentScene.name}',
        B29Result.ok,
        durationMs,
        _timer.elapsedMilliseconds,
        1,
      ),
    );
  }

  static B29Phase phaseAt(int elapsedMs, int totalMs) {
    var weight = 0;
    for (var i = 0; i < _weights.length; i++) {
      weight += _weights[i];
      if (elapsedMs < totalMs * weight / 300) return B29Phase.values[i];
    }
    return B29Phase.mixed;
  }

  static String _operationFor(B29Phase item) => switch (item) {
    B29Phase.environment => 'read_only_warmup',
    B29Phase.navigation => 'synthetic_module_switch',
    B29Phase.rendering => 'synthetic_scroll_blur',
    B29Phase.sqlite => 'isolated_sqlite_batch',
    B29Phase.graphMock => 'offline_mock_graph',
    B29Phase.mixed => 'controlled_mixed_load',
  };

  Future<void> _prepareSandbox() async {
    if (_repository != null) return;
    final temp = await getTemporaryDirectory();
    final parent = Directory(path.join(temp.path, 'jstudios_diagnostics_b32'));
    await parent.create(recursive: true);
    final directory = await parent.createTemp('owned_');
    final token = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    ).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final marker = File(path.join(directory.path, '.b32_ownership'));
    await marker.writeAsString(token, flush: true);
    _root = directory;
    _marker = token;
    _repository = await JStudiosSchoolRepository.open(
      tenantId: 'b30_synthetic_tenant',
      userId: 'b30_synthetic_user',
      rootDirectory: directory.path,
    );
  }

  static String _realSceneOperation(B29Scene scene) => switch (scene) {
    B29Scene.overview => 'widget_overview',
    B29Scene.subjects => 'widget_subjects',
    B29Scene.timetable => 'widget_timetable',
    B29Scene.glass => 'widget_timetable_glass',
    B29Scene.grades => 'widget_grades',
    B29Scene.settings => 'widget_report',
  };

  String _sqliteOperation(int writes) => writes == 0
      ? 'sqlite_read'
      : _atomicLast
      ? 'sqlite_atomic_write'
      : 'sqlite_legacy_write';

  Future<void> _prepareSceneRepository() async {
    await _prepareSandbox();
    final directory = Directory(path.join(_root!.path, 'scene'));
    await directory.create();
    final repo = await JStudiosSchoolRepository.open(
      tenantId: 'b30_scene_tenant',
      userId: 'b30_scene_user',
      rootDirectory: directory.path,
    );
    sceneRepository = repo;
    final ids = await repo.addSubjectsWithInitialGrades([
      for (var i = 0; i < 16; i++)
        (name: 'Testfach ${i + 1}', gradeTenths: 10 + i % 6 * 10),
    ], semester: '12.1');
    final store = JStudiosV070Store(repo);
    await store.ensureDefaultTemplate();
    for (var day = 0; day < 5; day++) {
      final slots = await store.templateDay(day + 1);
      await store.saveDay(DateTime(2026, 11, 23 + day), [
        for (var i = 0; i < slots.length; i++)
          slots[i].copyWith(
            subjectId: ids[(day * 3 + i) % ids.length],
            teacher: 'Testlehrer',
            room: 'R101',
          ),
      ], onlyThisDate: false);
    }
  }

  Future<int> _sqliteBatch() async {
    await _prepareSandbox();
    final repository = _repository!;
    if (_subjectCount >= 1000) {
      await repository.subjects();
      return 0;
    }
    var writes = 0;
    _atomicLast = (_subjectCount ~/ 20).isOdd;
    if (_atomicLast) {
      final start = _subjectCount;
      final items = [
        for (var i = start; i < min(start + 20, 1000); i++)
          (
            name: 'Synthetic_${i.toString().padLeft(5, '0')}',
            gradeTenths: i % 5 == 0 ? 10 + (i % 6) * 10 : null,
          ),
      ];
      final ids = await repository.addSubjectsWithInitialGrades(
        items,
        semester: 'synthetic',
      );
      _subjectCount += ids.length;
      writes =
          ids.length + items.where((item) => item.gradeTenths != null).length;
    } else {
      for (var i = 0; i < 20 && !cancelling; i++) {
        final serial = _subjectCount++;
        final id = await repository.addSubject(
          'Synthetic_${serial.toString().padLeft(5, '0')}',
        );
        writes++;
        if (serial % 5 == 0) {
          await repository.addGrade(
            subjectId: id,
            gradeTenths: 10 + (serial % 6) * 10,
            weight: 1,
            kind: 'other',
            semester: 'synthetic',
          );
          writes++;
        }
        // Keep the controlled dataset bounded at 1000 subjects.
        if (_subjectCount >= 1000) break;
      }
    }
    final rows = await repository.subjects();
    if (rows.length != _subjectCount) {
      throw StateError('Synthetic row count mismatch');
    }
    if (_subjectCount == 100 || _subjectCount == 500 || _subjectCount == 1000) {
      report.event(
        B29Event(
          B29Phase.sqlite,
          'dataset_checkpoint',
          B29Result.ok,
          0,
          _timer.elapsedMilliseconds,
          _subjectCount,
        ),
      );
    }
    return writes;
  }

  Future<B29Result> _graphCase() async {
    final caseId = _sequence % 6;
    final client = MockClient((request) async {
      // MockClient never sends any HTTP request, even for Graph-looking URLs.
      if (request.url.host != 'graph.microsoft.com' &&
          request.url.host != 'diagnostics-fixture.files.1drv.com') {
        throw StateError('Unexpected mock host');
      }
      if (caseId == 5) throw const SocketException('mock_socket');
      if (caseId == 4) throw TimeoutException('mock_timeout');
      if (request.url.path.endsWith('/special/approot')) {
        return caseId == 1
            ? http.Response('', 401)
            : http.Response('{"id":"mock-root"}', 200);
      }
      if (request.method == 'POST') {
        return http.Response('', caseId == 2 ? 409 : 412);
      }
      if (request.url.host == 'diagnostics-fixture.files.1drv.com') {
        return http.Response('{"simulation":true}', 200);
      }
      if (request.headers['If-None-Match'] == 'v1') {
        return http.Response('', 304);
      }
      return http.Response(
        '''{"id":"mock-item","eTag":"v1","size":19,
          "@microsoft.graph.downloadUrl":"https://diagnostics-fixture.files.1drv.com/data"}''',
        200,
      );
    });
    final graph = JStudiosV080GraphAppRoot(client: client);
    try {
      if (caseId == 2 || caseId == 3) {
        try {
          await graph.upload(
            token: 'synthetic-token',
            rootId: 'mock-root',
            previous: const JStudiosV080GraphFile(
              id: 'mock-item',
              etag: 'v1',
              content: '{}',
            ),
            json: '{"simulation":true}',
          );
        } on JStudiosV080GraphConflict {
          return B29Result.expectedFailure;
        }
        return B29Result.failed;
      }
      try {
        final first = await graph.read('synthetic-token');
        if (caseId == 0) {
          final cached = await graph.read('synthetic-token');
          if (cached.file?.etag == first.file?.etag &&
              first.file?.content == '{"simulation":true}') {
            // Exercise actual conservative three-way planner on mock hashes.
            final choice = JStudiosV080Planner.choose(
              local: 'local',
              remote: 'remote',
              base: 'base',
              localEmpty: false,
            );
            return choice == JStudiosV080Decision.conflict
                ? B29Result.ok
                : B29Result.failed;
          }
          return B29Result.failed;
        }
        return B29Result.failed;
      } on JStudiosV080GraphUnauthorized {
        return caseId == 1 ? B29Result.expectedFailure : B29Result.failed;
      } on TimeoutException {
        return caseId == 4 ? B29Result.expectedFailure : B29Result.failed;
      } on SocketException {
        return caseId == 5 ? B29Result.expectedFailure : B29Result.failed;
      } on JStudiosV080GraphException {
        return caseId == 5 ? B29Result.expectedFailure : B29Result.failed;
      }
    } finally {
      graph.dispose();
      client.close();
    }
  }

  Future<void> _cleanupOwnedSandbox() async {
    final scene = sceneRepository;
    sceneRepository = null;
    if (scene != null) await scene.close();
    final repo = _repository;
    _repository = null;
    if (repo != null) await repo.close();
    final owned = _root;
    final expected = _marker;
    _root = null;
    _marker = null;
    if (owned == null || expected == null) return;
    final temp = await getTemporaryDirectory();
    final permitted = path.join(temp.path, 'jstudios_diagnostics_b32');
    if (!path.isWithin(permitted, owned.path) ||
        !path.basename(owned.path).startsWith('owned_')) {
      throw StateError('Sandbox path safety check failed');
    }
    final marker = File(path.join(owned.path, '.b32_ownership'));
    if (!await marker.exists() || await marker.readAsString() != expected) {
      throw StateError('Sandbox ownership marker mismatch');
    }
    await owned.delete(recursive: true);
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
