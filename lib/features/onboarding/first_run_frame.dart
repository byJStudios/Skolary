import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../core/app_version.dart';

import '../../core/oobe_strings.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/design/color_pairs.dart';
import 'first_run_split.dart';

import '../../shared/widgets/skolary_wordmark.dart';

/// Presentation shared across the existing independent authorization gates.
/// No authentication, persistence or navigation side effects.
JStudiosV073GlassTheme firstRunPalette(int? preset) {
  final p =
      JStudiosV075ColorPair.presets[(preset ?? 0).clamp(
        0,
        JStudiosV075ColorPair.presets.length - 1,
      )];
  return JStudiosV073GlassTheme(
    base: p.glass,
    accent: p.accent,
    reflectance: p.reflectance,
    edge: p.edge,
    surface: p.surface,
  );
}

final _firstRunThemes = <Object, ThemeData>{};

ThemeData firstRunTheme(JStudiosV073GlassTheme palette) {
  final key = (
    palette.base,
    palette.accent,
    palette.reflectance,
    palette.edge,
    palette.surface,
    palette.blurStrength,
    palette.blurEnabled,
  );
  final cached = _firstRunThemes[key];
  if (cached != null) return cached;
  final colors =
      ColorScheme.fromSeed(
        seedColor: palette.accent,
        brightness: Brightness.dark,
      ).copyWith(
        surface: Colors.black,
        surfaceDim: Colors.black,
        surfaceBright: Colors.black,
        surfaceContainerLowest: Colors.black,
        surfaceContainerLow: palette.low,
        surfaceContainer: palette.glass,
        surfaceContainerHigh: palette.high,
        surfaceContainerHighest: palette.high,
        primary: palette.accent,
        onPrimary: palette.onAccent,
        primaryContainer: palette.selected,
        onPrimaryContainer: const Color(0xFFE7F0FF),
        outline: palette.outline,
        outlineVariant: palette.subtleOutline,
      );
  final theme = ThemeData.dark(useMaterial3: true).copyWith(
    scaffoldBackgroundColor: Colors.black,
    canvasColor: Colors.black,
    colorScheme: colors,
    extensions: [palette],
    cardTheme: CardThemeData(
      color: palette.low,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.low,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: palette.outline),
      ),
    ),
  );
  if (_firstRunThemes.length >= 24) _firstRunThemes.clear();
  _firstRunThemes[key] = theme;
  return theme;
}

/// Internal OOBE phases animate their changed content themselves. A second
/// platform route slide would move the entire safe area and hinge geometry.
/// Keep normal Navigator ownership, results and back semantics.
PageRoute<T> firstRunPhaseRoute<T>({required WidgetBuilder builder}) =>
    PageRouteBuilder<T>(
      fullscreenDialog: true,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    );

/// Device-local owner diagnostic; no school/account data or telemetry.
/// Frame timings are delivered in batches by Flutter's engine.
class FirstRunFrameProbe extends StatefulWidget {
  const FirstRunFrameProbe({super.key, required this.child});
  final Widget child;

  @override
  State<FirstRunFrameProbe> createState() => _FirstRunFrameProbeState();
}

class _FirstRunFrameProbeState extends State<FirstRunFrameProbe> {
  final _enabled =
      JStudiosAppVersion.developerBadge &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_enabled) {
      SchedulerBinding.instance.addTimingsCallback(_frames);
      debugPrint('SKOLARY_OOBE_FRAME_PROBE_BEGIN');
    }
  }

  void _frames(List<FrameTiming> frames) {
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    final samples = frames
        .map(
          (f) =>
              '${f.buildDuration.inMicroseconds}/${f.rasterDuration.inMicroseconds}/${f.totalSpan.inMicroseconds}',
        )
        .join(',');
    debugPrint('SKOLARY_OOBE_FRAME_US build/raster/total $samples');
  }

  @override
  void dispose() {
    if (_enabled) {
      SchedulerBinding.instance.removeTimingsCallback(_frames);
      debugPrint('SKOLARY_OOBE_FRAME_PROBE_END');
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class FirstRunHeader extends StatelessWidget {
  const FirstRunHeader({
    super.key,
    required this.language,
    required this.step,
    required this.total,
    this.reduceMotion = false,
  });
  final String language;
  final int step, total;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SkolaryWordmark(width: 168, reduceMotion: reduceMotion),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              OobeStrings(language).step(step, total),
              key: const ValueKey('oobe-progress'),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          for (var i = 0; i < total; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: SizedBox(
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: Colors.white24,
                    ),
                    child: RepaintBoundary(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(
                          begin: i < step - 1 ? 1 : 0,
                          end: i < step ? 1 : 0,
                        ),
                        duration:
                            reduceMotion ||
                                MediaQuery.disableAnimationsOf(context) ||
                                (SkolaryWordmarkScope.of(context)
                                        ?.reduceMotion ??
                                    false)
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        builder: (context, progress, child) => CustomPaint(
                          key: ValueKey('first-run-progress-fill-$i'),
                          painter: _FirstRunProgressPaint(
                            progress,
                            JStudiosV073GlassTheme.of(context).accent,
                            Directionality.of(context),
                          ),
                          child: child,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );
}

/// The animated fill is painted into fixed constraints; neither its width
/// nor a descendant's layout changes while the segment progresses.
class _FirstRunProgressPaint extends CustomPainter {
  const _FirstRunProgressPaint(this.progress, this.color, this.direction);
  final double progress;
  final Color color;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * progress.clamp(0.0, 1.0);
    if (width <= 0 || size.height <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          direction == TextDirection.ltr ? 0 : size.width - width,
          0,
          width,
          size.height,
        ),
        Radius.circular(size.height / 2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _FirstRunProgressPaint oldDelegate) =>
      progress != oldDelegate.progress ||
      color != oldDelegate.color ||
      direction != oldDelegate.direction;
}

/// Full-screen layout for the pre-auth and mandatory legal phases.
/// Header, scrollable content, actions and credits share one visual language.
class FirstRunFrame extends StatelessWidget {
  const FirstRunFrame({
    super.key,
    required this.language,
    required this.step,
    required this.total,
    required this.content,
    this.actions = const [],
    this.palette,
    this.information,
  });
  final String language;
  final int step, total;
  final Widget content;
  final Widget? information;
  final List<Widget> actions;
  final JStudiosV073GlassTheme? palette;
  @override
  Widget build(BuildContext context) {
    final header = step > 0
        ? FirstRunHeader(language: language, step: step, total: total)
        : const Align(
            alignment: Alignment.centerLeft,
            child: SkolaryWordmark(width: 200),
          );

    final form = FirstRunEntrance(
      key: ValueKey('setup-content-$step'),
      child: content,
    );
    final footer = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: actions,
    );
    Widget controls({required bool compact}) => LayoutBuilder(
      builder: (context, c) {
        if (c.maxHeight < 250 ||
            MediaQuery.textScalerOf(context).scale(16) > 24) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (compact) ...[header, const SizedBox(height: 16)],
                form,
                const SizedBox(height: 16),
                footer,
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compact) ...[header, const SizedBox(height: 20)],
            Expanded(
              child: FirstRunPaneBody(
                center: !compact || step == 3 || step == 4,
                child: form,
              ),
            ),
            if (actions.isNotEmpty) ...[const SizedBox(height: 12), footer],
          ],
        );
      },
    );
    return FirstRunFrameProbe(
      child: Theme(
        data: firstRunTheme(palette ?? JStudiosV073GlassTheme.of(context)),
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            minimum: const EdgeInsets.only(bottom: 12),
            child: FirstRunSplit(
              initialOrigin: Offset(
                MediaQuery.paddingOf(context).left,
                MediaQuery.paddingOf(context).top,
              ),
              information: FirstRunInformation(
                header: header,
                body:
                    information ??
                    Icon(
                      Icons.school_outlined,
                      size: 96,
                      color: (palette ?? JStudiosV073GlassTheme.of(context))
                          .accent,
                    ),
              ),
              controls: controls(compact: false),
              fallback: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: controls(compact: true),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Short content is balanced within the available pane; long content scrolls.
class FirstRunPaneBody extends StatelessWidget {
  const FirstRunPaneBody({
    super.key,
    required this.child,
    this.controller,
    this.center = true,
  });
  final Widget child;
  final ScrollController? controller;
  final bool center;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      controller: controller,
      primary: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: c.maxHeight),
        child: Column(
          mainAxisAlignment: center
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [child],
        ),
      ),
    ),
  );
}

class FirstRunInformation extends StatelessWidget {
  const FirstRunInformation({
    super.key,
    required this.header,
    required this.body,
  });
  final Widget header, body;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      if (c.maxHeight < 240 ||
          MediaQuery.textScalerOf(context).scale(16) > 24) {
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [header, const SizedBox(height: 16), body],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 16),
          Expanded(child: FirstRunPaneBody(child: body)),
        ],
      );
    },
  );
}

/// Brief entrance of new phase content without retaining outgoing controls.
/// No animated layout, focus handoff or theme/glass capture.
class FirstRunEntrance extends StatefulWidget {
  const FirstRunEntrance({
    super.key,
    required this.child,
    this.reduceMotion = false,
  });
  final Widget child;
  final bool reduceMotion;

  @override
  State<FirstRunEntrance> createState() => _FirstRunEntranceState();
}

class _FirstRunEntranceState extends State<FirstRunEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  bool _scheduled = false;

  bool get _reduced =>
      widget.reduceMotion ||
      MediaQuery.disableAnimationsOf(context) ||
      (SkolaryWordmarkScope.of(context)?.reduceMotion ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant FirstRunEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    _prepare();
  }

  void _prepare() {
    if (_reduced) {
      _clock.value = 1;
    } else if (!_scheduled) {
      _scheduled = true;
      // Let the new phase finish its initial layout/paint before starting
      // movement. This is a frame boundary, not a blocking startup delay.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_reduced && _clock.value < 1) _clock.forward();
      });
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _clock,
    child: RepaintBoundary(child: widget.child),
    builder: (context, child) {
      final progress = Curves.easeOutCubic.transform(_clock.value);
      return Transform.translate(
        offset: Offset(-6 * (1 - progress), -6 * (1 - progress)),
        child: child,
      );
    },
  );
}
