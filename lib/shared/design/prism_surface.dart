import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'glass_theme.dart';
import 'prism_sweep.dart';

bool _sameDesign(JStudiosV073GlassTheme a, JStudiosV073GlassTheme b) =>
    a.base == b.base &&
    a.accent == b.accent &&
    a.reflectance == b.reflectance &&
    a.edge == b.edge &&
    a.surface == b.surface;

class _Region {
  const _Region(this.end, this.palette);
  final double end;
  final JStudiosV073GlassTheme palette;
}

/// A single paint-only timeline, in the coordinate space of the host.
/// Regions describe the currently visible composition, never captured pixels.
class _PrismTimeline extends ChangeNotifier {
  _PrismTimeline(this.target, this.rootKey) : _previous = [_Region(1, target)];
  JStudiosV073GlassTheme target;
  final GlobalKey rootKey;
  List<_Region> _previous;
  double _progress = 1;
  bool get active => _progress < 1;
  Size? _pathSize;
  double? _pathProgress;
  List<_Region>? _pathPrevious;
  List<(JStudiosV073GlassTheme, Path)>? _paths;

  // All surfaces share the same root-space clip geometry. Compute the path
  // differences once per frame, rather than once per individual panel.
  List<(JStudiosV073GlassTheme, Path)> paths(Size size) {
    if (_pathSize == size &&
        _pathProgress == _progress &&
        identical(_pathPrevious, _previous)) {
      return _paths!;
    }
    final result = <(JStudiosV073GlassTheme, Path)>[];
    Path boundary(double end) => end >= 1
        ? (Path()..addRect(Offset.zero & size))
        : PrismSweepClipper(end).getClip(size);
    var start = 0.0;
    for (final region in regions) {
      final path = start == 0
          ? boundary(region.end)
          : Path.combine(
              PathOperation.difference,
              boundary(region.end),
              boundary(start),
            );
      result.add((region.palette, path));
      start = region.end;
    }
    _pathSize = size;
    _pathProgress = _progress;
    _pathPrevious = _previous;
    return _paths = result;
  }

  List<_Region> get regions => _progress >= 1
      ? [_Region(1, target)]
      : [
          if (_progress > 0) _Region(_progress, target),
          ..._previous.where((r) => r.end > _progress),
        ];

  void begin(JStudiosV073GlassTheme next) {
    _previous = regions;
    target = next;
    _progress = 0;
    notifyListeners();
  }

  void reset(JStudiosV073GlassTheme next) {
    target = next;
    _previous = [_Region(1, next)];
    _progress = 1;
    notifyListeners();
  }

  void advance(double value) {
    final next = (prismSweepCurve.transform(value) * 2048).round() / 2048;
    if (next == _progress) return;
    _progress = next;
    if (next >= 1) _previous = [_Region(1, target)];
    notifyListeners();
  }

  RenderBox? get root {
    final box = rootKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }
}

class _PrismScope extends InheritedWidget {
  const _PrismScope({required this.timeline, required super.child});
  final _PrismTimeline timeline;

  static _PrismTimeline? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PrismScope>()?.timeline;

  @override
  bool updateShouldNotify(_PrismScope oldWidget) =>
      timeline != oldWidget.timeline;
}

/// Coordinates only opt-in visual paint. The child is not copied, captured,
/// replaced on a design selection, or animated as a whole.
class PrismPaletteHost extends StatefulWidget {
  const PrismPaletteHost({
    super.key,
    required this.palette,
    required this.child,
    this.enabled = true,
    this.reduceMotion = false,
  });
  final JStudiosV073GlassTheme palette;
  final Widget child;
  final bool enabled, reduceMotion;
  @override
  State<PrismPaletteHost> createState() => _PrismPaletteHostState();
}

class _PrismPaletteHostState extends State<PrismPaletteHost>
    with SingleTickerProviderStateMixin {
  final _root = GlobalKey(debugLabel: 'prism-viewport');
  late final _PrismTimeline _timeline;
  late final AnimationController _clock;
  bool get _reduced =>
      widget.reduceMotion ||
      MediaQuery.maybeOf(context)?.disableAnimations == true;

  @override
  void initState() {
    super.initState();
    _timeline = _PrismTimeline(widget.palette, _root);
    _clock = AnimationController(
      vsync: this,
      duration: prismSweepDuration,
      value: 1,
    )..addListener(() => _timeline.advance(_clock.value));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced) {
      _clock.stop();
      _timeline.reset(widget.palette);
    }
  }

  @override
  void didUpdateWidget(covariant PrismPaletteHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || !oldWidget.enabled || _reduced) {
      _clock.stop();
      _timeline.reset(widget.palette);
    } else if (!_sameDesign(oldWidget.palette, widget.palette)) {
      _clock.stop();
      _timeline.begin(widget.palette);
      _clock.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    _timeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    key: _root,
    child: _PrismScope(timeline: _timeline, child: widget.child),
  );
}

typedef PrismDecorationBuilder = BoxDecoration Function(
  JStudiosV073GlassTheme palette,
);

/// Paints a single real decoration in disjoint diagonal regions. Inactive
/// surfaces retain the original BoxDecoration exactly. The child is painted
/// once, with its normal semantics, focus, layout, and pointer handling.
class PrismDecoratedBox extends StatelessWidget {
  const PrismDecoratedBox({
    super.key,
    required this.palette,
    required this.decoration,
    required this.child,
  });
  final JStudiosV073GlassTheme palette;
  final PrismDecorationBuilder decoration;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final timeline = _PrismScope.of(context);
    if (timeline == null) {
      return DecoratedBox(decoration: decoration(palette), child: child);
    }
    return _PrismRenderWidget(
      timeline: timeline,
      palette: palette,
      decoration: decoration,
      configuration: createLocalImageConfiguration(context),
      child: child,
    );
  }
}

class _PrismRenderWidget extends SingleChildRenderObjectWidget {
  const _PrismRenderWidget({
    required this.timeline,
    required this.palette,
    required this.decoration,
    required this.configuration,
    required super.child,
  });
  final _PrismTimeline timeline;
  final JStudiosV073GlassTheme palette;
  final PrismDecorationBuilder decoration;
  final ImageConfiguration configuration;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPrismDecoration(timeline, palette, decoration, configuration);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPrismDecoration renderObject,
  ) => renderObject.update(timeline, palette, decoration, configuration);
}

class _RenderPrismDecoration extends RenderProxyBox {
  _RenderPrismDecoration(
    this._timeline,
    this._palette,
    this._decoration,
    this._configuration,
  );
  _PrismTimeline _timeline;
  JStudiosV073GlassTheme _palette;
  PrismDecorationBuilder _decoration;
  ImageConfiguration _configuration;
  final _painters = <JStudiosV073GlassTheme, BoxPainter>{};

  void _clearPainters() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }

  @override
  bool hitTestSelf(Offset position) =>
      _decoration(_palette)
          .hitTest(size, position, textDirection: _configuration.textDirection);

  @override
  void dispose() {
    _clearPainters();
    super.dispose();
  }

  void update(
    _PrismTimeline timeline,
    JStudiosV073GlassTheme palette,
    PrismDecorationBuilder decoration,
    ImageConfiguration configuration,
  ) {
    if (_timeline != timeline) {
      if (attached) _timeline.removeListener(markNeedsPaint);
      _timeline = timeline;
      if (attached) _timeline.addListener(markNeedsPaint);
    }
    _clearPainters();
    _palette = palette;
    _decoration = decoration;
    _configuration = configuration;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _timeline.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _timeline.removeListener(markNeedsPaint);
    super.detach();
  }

  void _draw(Canvas canvas, Offset offset, JStudiosV073GlassTheme palette) {
    if (_painters.length >= 24 && !_painters.containsKey(palette)) {
      _painters.remove(_painters.keys.first)?.dispose();
    }
    final painter = _painters.putIfAbsent(
      palette,
      () => _decoration(palette).createBoxPainter(markNeedsPaint),
    );
    painter.paint(canvas, offset, _configuration.copyWith(size: size));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final regions = _timeline.regions;
    final root = _timeline.root;
    final canvas = context.canvas;
    if (regions.length <= 1 || root == null || root.size.isEmpty) {
      // At rest use the current actual theme, including non-preset settings.
      _draw(
        canvas,
        offset,
        regions.length == 1 &&
                regions.first.end == 1 &&
                !_sameDesign(regions.first.palette, _timeline.target)
            ? regions.first.palette
            : _palette,
      );
    } else {
      final inverse = Matrix4.tryInvert(getTransformTo(root));
      if (inverse == null) {
        _draw(canvas, offset, _palette);
      } else {
        for (final (palette, path) in _timeline.paths(root.size)) {
          canvas.save();
          canvas.clipPath(
            path.transform(inverse.storage).shift(offset),
            doAntiAlias: false,
          );
          _draw(canvas, offset, palette);
          canvas.restore();
        }
      }
    }
    super.paint(context, offset);
  }
}

/// Recolors only a monochrome accent glyph. A stable white alpha mask
/// avoids color-dependent text rasterization when interrupted. The small
/// opt-in glyph has a shader layer, never a second widget or blur layer.
class PrismTint extends StatelessWidget {
  const PrismTint({
    super.key,
    required this.color,
    required this.buildGlyph,
    this.enabled = true,
  });
  final Color color;
  final Widget Function(Color) buildGlyph;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final timeline = _PrismScope.of(context);
    return !enabled || timeline == null
        ? buildGlyph(color)
        : _PrismTintWidget(
            timeline: timeline,
            color: color,
            child: buildGlyph(Colors.white),
          );
  }
}

class _PrismTintWidget extends SingleChildRenderObjectWidget {
  const _PrismTintWidget({
    required this.timeline,
    required this.color,
    required super.child,
  });
  final _PrismTimeline timeline;
  final Color color;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPrismTint(timeline, color);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPrismTint renderObject,
  ) => renderObject.update(timeline, color);
}

class _RenderPrismTint extends RenderProxyBox {
  _RenderPrismTint(this._timeline, this._color);
  _PrismTimeline _timeline;
  Color _color;

  void update(_PrismTimeline value, Color color) {
    if (_timeline != value) {
      if (attached) _timeline.removeListener(markNeedsPaint);
      _timeline = value;
      if (attached) _timeline.addListener(markNeedsPaint);
    }
    _color = color;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _timeline.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _timeline.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    var from = Offset.zero, to = const Offset(1, 0);
    var colors = [_color, _color];
    var stops = [0.0, 1.0];
    final root = _timeline.root;
    if (_timeline.active && root != null && !root.size.isEmpty) {
      final transform = getTransformTo(root);
      double position(Offset local) {
        final pt = MatrixUtils.transformPoint(transform, local);
        return (pt.dx / root.size.width + pt.dy / root.size.height) / 2;
      }

      final t0 = position(Offset.zero);
      final axis = Offset(
        position(const Offset(1, 0)) - t0,
        position(const Offset(0, 1)) - t0,
      );
      final d = axis.distanceSquared;
      if (d.isFinite && d > 0 && t0.isFinite) {
        from = axis * (-t0 / d);
        to = from + axis / d;
        colors = <Color>[];
        stops = <double>[];
        var start = 0.0;
        for (final region in _timeline.regions) {
          colors.addAll([region.palette.accent, region.palette.accent]);
          stops.addAll([start, region.end]);
          start = region.end;
        }
      }
    }
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    layer = mask;
    mask
      ..shader = ui.Gradient.linear(from, to, colors, stops)
      ..maskRect = offset & size
      ..blendMode = BlendMode.srcIn;
    context.pushLayer(mask, super.paint, offset);
  }
}
