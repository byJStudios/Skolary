import 'package:material_ui/material_ui.dart';

import '../../core/app_strings.dart';
import 'glass_theme.dart';

const prismSweepCurve = Cubic(0.65, 0.02, 0.20, 0.98);
const prismSweepDuration = Duration(milliseconds: 650);

/// A normalized diagonal reveal, with no painted boundary or overlay.
class PrismSweepClipper extends CustomClipper<Path> {
  const PrismSweepClipper(this.progress);
  final double progress;
  @override
  Path getClip(Size size) {
    final t = progress.clamp(0.0, 1.0) * 2;
    return Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * t, 0)
      ..lineTo(0, size.height * t)
      ..close();
  }

  @override
  bool shouldReclip(PrismSweepClipper oldClipper) =>
      oldClipper.progress != progress;
}

/// Only non-interactive sample surfaces are rendered twice. No snapshots
/// of real records, no duplicate interactive application or navigation tree.
/// A rapid new selection supersedes the running sweep immediately.
class PrismDesignPreview extends StatefulWidget {
  const PrismDesignPreview({
    super.key,
    required this.palette,
    required this.name,
    required this.language,
    this.reduceMotion = false,
    this.maxSampleHeight,
    this.isolateStaticSample = false,
  });
  final JStudiosV073GlassTheme palette;
  final String name, language;
  final bool reduceMotion;
  final double? maxSampleHeight;
  final bool isolateStaticSample;
  @override
  State<PrismDesignPreview> createState() => _PrismDesignPreviewState();
}

class _PrismDesignPreviewState extends State<PrismDesignPreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late List<_PrismLayer> _previous;

  // Quantize only the reveal boundary (subpixel at typical preview sizes).
  // This bounds retained interrupted regions even under prolonged input.
  double get _progress =>
      (prismSweepCurve.transform(_controller.value) * 2048).round() / 2048;

  void _freeze(JStudiosV073GlassTheme target) {
    final progress = _progress;
    _previous = [
      if (progress > 0) _PrismLayer(progress, target),
      ..._previous.where((layer) => layer.end > progress),
    ];
  }

  @override
  void initState() {
    super.initState();
    _previous = [_PrismLayer(1, widget.palette)];
    _controller = AnimationController(
      vsync: this,
      duration: prismSweepDuration,
      value: 1,
    );
  }

  bool get _reduced =>
      widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced) {
      _previous = [_PrismLayer(1, widget.palette)];
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant PrismDesignPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.palette, b = widget.palette;
    if (a.base != b.base ||
        a.accent != b.accent ||
        a.reflectance != b.reflectance ||
        a.edge != b.edge ||
        a.surface != b.surface) {
      // Start at the actual visible composition, not the last target.
      // No captured pixels, extra widgets, or queued animations.
      if (_reduced) {
        _previous = [_PrismLayer(1, b)];
        _controller.value = 1;
      } else {
        _freeze(a);
        _controller.forward(from: 0);
      }
    } else if (_reduced) {
      _previous = [_PrismLayer(1, b)];
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppStrings(widget.language);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.name, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: widget.maxSampleHeight == null
                  ? double.infinity
                  : widget.maxSampleHeight! * 1.75,
            ),
            child: RepaintBoundary(
              child: AspectRatio(
                aspectRatio: 1.75,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, sample) => CustomPaint(
                      key: const ValueKey('prism-preview-paint'),
                      painter: _SamplePainter(
                        _previous,
                        widget.palette,
                        _progress,
                      ),
                      child: sample ?? _sample(texts),
                    ),
                    child: widget.isolateStaticSample
                        ? RepaintBoundary(child: _sample(texts))
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sample(AppStrings texts) => LayoutBuilder(
    builder: (context, c) => Stack(
      children: [
        Positioned(
          left: c.maxWidth * .07,
          top: c.maxHeight * .07,
          child: Text(
            texts('dashboard'),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Positioned(
          left: c.maxWidth * .09,
          top: c.maxHeight * .32,
          child: Icon(Icons.school_outlined, color: Colors.white, size: 22),
        ),
        Positioned(
          left: c.maxWidth * .56,
          top: c.maxHeight * .32,
          child: Icon(
            Icons.calendar_today_outlined,
            color: Colors.white,
            size: 22,
          ),
        ),
      ],
    ),
  );
}

class _PrismLayer {
  const _PrismLayer(this.end, this.palette);
  final double end;
  final JStudiosV073GlassTheme palette;
}

class _SamplePainter extends CustomPainter {
  _SamplePainter(this.previous, this.next, this.progress);
  final List<_PrismLayer> previous;
  final JStudiosV073GlassTheme next;
  final double progress;
  void _draw(Canvas canvas, Size s, JStudiosV073GlassTheme t) {
    final w = s.width, h = s.height;
    void card(double x, double y, double width, double height) {
      final rect = Rect.fromLTWH(x * w, y * h, width * w, height * h);
      final r = RRect.fromRectAndRadius(rect, Radius.circular(h * .06));
      canvas.drawRRect(
        r,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Color.alphaBlend(
                t.accent.withValues(alpha: t.reflectance),
                t.glass,
              ),
              t.high,
            ],
          ).createShader(rect),
      );
      canvas.drawRRect(
        r,
        Paint()
          ..color = t.outline
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    card(.04, .23, .44, .37);
    card(.52, .23, .44, .37);
    card(.04, .64, .92, .13);
    card(.14, .81, .72, .13);
    for (final x in [.24, .41, .59, .76]) {
      canvas.drawCircle(
        Offset(x * w, .875 * h),
        h * .018,
        Paint()..color = t.accent,
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * .09, h * .49, w * .22, h * .025),
        const Radius.circular(4),
      ),
      Paint()..color = t.accent,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * .57, h * .49, w * .22, h * .025),
        const Radius.circular(4),
      ),
      Paint()..color = t.accent,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    if (progress >= 1) {
      _draw(canvas, size, next);
      return;
    }
    // Largest (base) region first, then smaller triangular reveals.
    // The clips use a hard boundary: no composited seam or bright line.
    for (final layer in previous.reversed) {
      if (layer.end <= progress) continue;
      if (layer.end >= 1) {
        _draw(canvas, size, layer.palette);
      } else {
        canvas.save();
        canvas.clipPath(
          PrismSweepClipper(layer.end).getClip(size),
          doAntiAlias: false,
        );
        _draw(canvas, size, layer.palette);
        canvas.restore();
      }
    }
    if (progress <= 0) return;
    canvas.save();
    canvas.clipPath(
      PrismSweepClipper(progress).getClip(size),
      doAntiAlias: false,
    );
    _draw(canvas, size, next);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SamplePainter other) =>
      other.previous != previous ||
      other.next != next ||
      other.progress != progress;
}
