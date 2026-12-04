import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/app_brand.dart';
import 'skolary_wordmark_geometry.dart';

/// One typing epoch per app/setup session, independent of screen rebuilds.
class SkolaryWordmarkSession {
  DateTime? _start;
  bool _complete = false;

  int elapsed(DateTime now, {required bool reduced}) {
    _start ??= now;
    if (reduced) _complete = true;
    final elapsed = now.difference(_start!).inMilliseconds;
    if (elapsed >= SkolaryWordmarkPhase.creditFinish) _complete = true;
    return _complete ? SkolaryWordmarkPhase.creditFinish : elapsed;
  }
}

class SkolaryWordmarkScope extends InheritedWidget {
  const SkolaryWordmarkScope({
    super.key,
    required this.session,
    this.reduceMotion = false,
    required super.child,
  });
  final SkolaryWordmarkSession session;
  final bool reduceMotion;

  static SkolaryWordmarkScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SkolaryWordmarkScope>();

  // A pushed route is a sibling, not a child of the source route.
  static Widget carry(BuildContext context, Widget child) {
    final scope = context.getInheritedWidgetOfExactType<SkolaryWordmarkScope>();
    return scope == null
        ? child
        : SkolaryWordmarkScope(
            session: scope.session,
            reduceMotion: scope.reduceMotion,
            child: child,
          );
  }

  @override
  bool updateShouldNotify(SkolaryWordmarkScope oldWidget) =>
      oldWidget.session != session || oldWidget.reduceMotion != reduceMotion;
}

/// Website motion.js, exact hero data-key-times and data-cursor-offsets.
class SkolaryWordmarkPhase {
  const SkolaryWordmarkPhase(
    this.typed,
    this.cursorVisible,
    this.creditVisible, {
    this.creditOpacity = 1,
  });
  static const delay = 1400;
  static const keyTimes = [1200, 1400, 1510, 1620, 1740, 1850, 1960];
  static const cursorOffsets = [-524, -438, -354, -273, -221, -145, -86, 0];
  static const finish = delay + 1960;
  static const creditFinish = finish + 400;
  final int typed;
  final bool cursorVisible, creditVisible;
  final double creditOpacity;

  static SkolaryWordmarkPhase at(
    int elapsed,
    int wallTime, {
    bool reduced = false,
  }) {
    if (reduced) return const SkolaryWordmarkPhase(7, true, true);
    final t = elapsed - delay;
    final typed = keyTimes.where((ms) => t >= ms).length;
    final done = typed == keyTimes.length;
    return SkolaryWordmarkPhase(
      typed,
      t >= 0 && (done ? wallTime % 1000 < 500 : t < 500 || t >= 1000),
      done,
      creditOpacity: done
          ? Curves.easeOutCubic.transform(
              ((elapsed - finish) / 400).clamp(0.0, 1.0),
            )
          : 0,
    );
  }

  static int nextTick(int elapsed, int wallTime) {
    if (elapsed >= creditFinish) return 500 - wallTime % 500;
    if (elapsed >= finish) {
      return math.min(
        16,
        math.min(creditFinish - elapsed, 500 - wallTime % 500),
      );
    }
    for (final boundary in [
      delay,
      delay + 500,
      delay + 1000,
      ...keyTimes.map((ms) => delay + ms),
    ]) {
      if (boundary > elapsed) return boundary - elapsed;
    }
    return 500;
  }
}

/// No animation controller or perpetual vsync: a single timer schedules only
/// glyph changes and half-second cursor edges. Hidden/paused routes stop it.
class SkolaryWordmark extends StatefulWidget {
  const SkolaryWordmark({
    super.key,
    this.width = 168,
    this.session,
    this.reduceMotion = false,
  });
  final double width;
  final SkolaryWordmarkSession? session;
  final bool reduceMotion;

  @override
  State<SkolaryWordmark> createState() => _SkolaryWordmarkState();
}

class _SkolaryWordmarkState extends State<SkolaryWordmark>
    with WidgetsBindingObserver {
  final _localSession = SkolaryWordmarkSession();
  late SkolaryWordmarkSession _session = _localSession;
  Timer? _timer;
  bool _visible = true, _reduced = false;
  SkolaryWordmarkPhase _phase = const SkolaryWordmarkPhase(0, false, false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configure();
  }

  @override
  void didUpdateWidget(covariant SkolaryWordmark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.reduceMotion != widget.reduceMotion) {
      _configure();
    }
  }

  void _configure() {
    final scope = SkolaryWordmarkScope.of(context);
    _session = widget.session ?? scope?.session ?? _localSession;
    _reduced =
        widget.reduceMotion ||
        (scope?.reduceMotion ?? false) ||
        MediaQuery.disableAnimationsOf(context);
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _refresh();
    if (mounted) setState(() {});
  }

  void _refresh() {
    _timer?.cancel();
    _timer = null;
    final now = DateTime.now();
    final elapsed = _session.elapsed(now, reduced: _reduced);
    final wall = now.millisecondsSinceEpoch;
    _phase = SkolaryWordmarkPhase.at(elapsed, wall, reduced: _reduced);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_visible ||
        _reduced ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    _timer = Timer(
      Duration(
        milliseconds: SkolaryWordmarkPhase.nextTick(
          elapsed,
          wall,
        ).clamp(1, 2000),
      ),
      () {
        if (!mounted) return;
        setState(_refresh);
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: SkolaryBrand.fullName,
    child: RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.width * 164 / 684,
        child: CustomPaint(
          painter: _WordmarkPainter(
            phase: _phase,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    ),
  );
}

class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter({required this.phase, required this.color});
  final SkolaryWordmarkPhase phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 684, size.height / 164);
    if (scale <= 0) return;
    canvas.save();
    canvas.translate(8 * scale, (size.height - 164 * scale) / 2 + 8 * scale);
    canvas.scale(scale);
    final paint = Paint()..color = color;
    for (var i = 0; i <= phase.typed; i++) {
      canvas.drawPath(skolaryWebsitePaths[i], paint);
    }
    if (phase.cursorVisible) {
      canvas.save();
      canvas.translate(
        SkolaryWordmarkPhase.cursorOffsets[phase.typed].toDouble(),
        0,
      );
      canvas.drawPath(skolaryWebsitePaths[8], paint);
      canvas.restore();
    }
    if (phase.creditVisible) {
      paint.color = color.withValues(alpha: color.a * phase.creditOpacity);
      canvas.drawPath(skolaryWebsitePaths[9], paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WordmarkPainter oldDelegate) =>
      color != oldDelegate.color ||
      phase.typed != oldDelegate.phase.typed ||
      phase.cursorVisible != oldDelegate.phase.cursorVisible ||
      phase.creditVisible != oldDelegate.phase.creditVisible ||
      phase.creditOpacity != oldDelegate.phase.creditOpacity;
}
