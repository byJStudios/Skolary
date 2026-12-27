// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;

import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:material_ui/material_ui.dart';

/// The wave travels independently of the measured fraction. A null value
/// moves a separate segment along the track without implying a percentage.
class WavyProgressIndicator extends StatefulWidget {
  const WavyProgressIndicator({
    super.key,
    this.value,
    this.color,
    this.trackColor,
    this.semanticsLabel,
  }) : assert(value == null || (value >= 0 && value <= 1));
  final double? value;
  final Color? color, trackColor;
  final String? semanticsLabel;
  @override
  State<WavyProgressIndicator> createState() => _WavyProgressIndicatorState();
}

class _WavyProgressIndicatorState extends State<WavyProgressIndicator>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  bool _reduced = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(WavyProgressIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final active = !_reduced && widget.value != 0 && widget.value != 1;
    if (active && !_phase.isAnimating) {
      _phase.repeat();
    } else if (!active && _phase.isAnimating) {
      _phase.reset();
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = widget.value;
    return Semantics(
      role: value == null
          ? SemanticsRole.loadingSpinner
          : SemanticsRole.progressBar,
      minValue: value == null ? null : '0',
      maxValue: value == null ? null : '100',
      label: widget.semanticsLabel,
      value: value == null ? null : '${(value * 100).floor()}',
      child: RepaintBoundary(
        child: CustomPaint(
          size: const Size(double.infinity, 16),
          painter: _WavePainter(
            _phase,
            value,
            widget.color ?? scheme.primary,
            widget.trackColor ?? scheme.surfaceContainerHighest,
            Directionality.of(context),
            _reduced,
          ),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(
    this.phase,
    this.value,
    this.active,
    this.track,
    this.direction,
    this.reduced,
  ) : super(repaint: phase);
  final Animation<double> phase;
  final double? value;
  final Color active, track;
  final TextDirection direction;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 4 || size.height < 4) return;
    canvas.save();
    if (direction == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    const radius = 2.0, gap = 8.0, wavelength = 24.0;
    final y = size.height / 2;
    final width = size.width - 2 * radius;
    final t = phase.value;
    final unknown = value == null;
    final start =
        radius +
        (unknown
            ? width * .32 * (reduced ? 1 : 1 - math.cos(2 * math.pi * t))
            : 0);
    final end = unknown ? start + width * .36 : radius + width * value!;
    final pen = Paint()
      ..strokeWidth = 2 * radius
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..color = track;
    if (start > radius + gap) {
      canvas.drawLine(Offset(radius, y), Offset(start - gap, y), pen);
    }
    if (end + gap < size.width - radius) {
      canvas.drawLine(
        Offset(value == 0 ? radius : end + gap, y),
        Offset(size.width - radius, y),
        pen,
      );
      canvas.drawCircle(
        Offset(size.width - radius, y),
        radius,
        Paint()..color = active,
      );
    }
    if (end > start) {
      final amplitude =
          math.min(3.0, y - radius) *
          (unknown ? 1.0 : math.min(1.0, math.min(value!, 1 - value!) * 12));
      final path = Path()..moveTo(start, y);
      for (double x = start + 1.5; x < end; x += 1.5) {
        final taper = math.min(1.0, math.min(x - start, end - x) / 6);
        path.lineTo(
          x,
          y +
              amplitude *
                  taper *
                  math.sin(2 * math.pi * (x / wavelength - 3 * t)),
        );
      }
      path.lineTo(end, y);
      canvas.drawPath(path, pen..color = active);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.value != value ||
      old.active != active ||
      old.track != track ||
      old.direction != direction ||
      old.phase != phase ||
      old.reduced != reduced;
}
