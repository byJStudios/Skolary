import 'dart:math' as math;
import 'dart:ui';

enum SignatureTool { pen, strokeEraser, radiusEraser }

/// All coordinates are in the same 680 x 200 document space, regardless of
/// viewport size. Raster templates remain separate from editable strokes.
class SignatureDrawing {
  static const size = Size(680, 200);
  static const inkWidth = 3.2;
  static const _historyLimit = 32;
  List<List<Offset>> _strokes = [];
  final _undo = <List<List<Offset>>>[];
  final _redo = <List<List<Offset>>>[];
  int revision = 0;

  List<List<Offset>> get strokes => _strokes;
  bool get isBlank => _strokes.isEmpty;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  static List<List<Offset>> _copy(List<List<Offset>> value) =>
      value.map((s) => List<Offset>.of(s)).toList();

  SignatureDrawing copy() {
    final result = SignatureDrawing()
      .._strokes = _copy(_strokes)
      ..revision = revision;
    result._undo.addAll(_undo.map(_copy));
    result._redo.addAll(_redo.map(_copy));
    return result;
  }

  void beginEdit() {
    _undo.add(_copy(_strokes));
    if (_undo.length > _historyLimit) _undo.removeAt(0);
    _redo.clear();
  }

  void startStroke(Offset point) {
    _strokes.add([point]);
    revision++;
  }

  void extendStroke(Offset point) {
    if (_strokes.isEmpty || _strokes.last.last == point) return;
    _strokes.last.add(point);
    revision++;
  }

  void clear() {
    if (isBlank) return;
    beginEdit();
    _strokes = [];
    revision++;
  }

  void undo() {
    if (!canUndo) return;
    _redo.add(_copy(_strokes));
    _strokes = _undo.removeLast();
    revision++;
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(_copy(_strokes));
    _strokes = _redo.removeLast();
    revision++;
  }

  static double _distanceSquared(Offset p, Offset a, Offset b) {
    final d = b - a;
    final length = d.distanceSquared;
    if (length == 0) return (p - a).distanceSquared;
    final t = (((p.dx - a.dx) * d.dx + (p.dy - a.dy) * d.dy) / length).clamp(
      0.0,
      1.0,
    );
    return (p - (a + d * t)).distanceSquared;
  }

  static bool _hit(List<Offset> stroke, Offset center, double radius) {
    final r2 = radius * radius;
    if (stroke.length == 1) {
      return (stroke.single - center).distanceSquared <= r2;
    }
    for (var i = 1; i < stroke.length; i++) {
      if (_distanceSquared(center, stroke[i - 1], stroke[i]) <= r2) return true;
    }
    return false;
  }

  /// Clip each polyline segment against a disk, retaining exact intersection
  /// endpoints. Sparse pointer samples cannot leave an invisible bridge.
  static List<List<Offset>> _clip(
    List<Offset> stroke,
    Offset center,
    double r,
  ) {
    final r2 = r * r;
    if (stroke.length == 1) {
      return (stroke.single - center).distanceSquared <= r2 ? [] : [stroke];
    }
    final result = <List<Offset>>[];
    var current = <Offset>[];
    void flush() {
      if (current.isNotEmpty) result.add(current);
      current = <Offset>[];
    }

    void append(Offset a, Offset b) {
      if (current.isEmpty || (current.last - a).distanceSquared > 1e-10) {
        flush();
        current.add(a);
      }
      if (current.last != b) current.add(b);
    }

    for (var i = 1; i < stroke.length; i++) {
      final a = stroke[i - 1], b = stroke[i], d = b - a, q = a - center;
      final aa = d.distanceSquared;
      if (aa == 0) {
        if (q.distanceSquared > r2) {
          append(a, b);
        } else {
          flush();
        }
        continue;
      }
      final bb = 2 * (q.dx * d.dx + q.dy * d.dy);
      final cc = q.distanceSquared - r2;
      final disc = bb * bb - 4 * aa * cc;
      if (disc <= 0) {
        append(a, b);
        continue;
      }
      final root = math.sqrt(disc);
      final lo = (-bb - root) / (2 * aa), hi = (-bb + root) / (2 * aa);
      if (hi <= 0 || lo >= 1) {
        append(a, b);
        continue;
      }
      if (lo > 0) append(a, a + d * lo);
      flush();
      if (hi < 1) append(a + d * hi, b);
    }
    flush();
    return result;
  }

  /// Sample a swept eraser path with overlapping disks, clipping actual line
  /// segments rather than merely deleting sampled input points.
  void erase(Offset from, Offset to, double radius, SignatureTool tool) {
    if (isBlank || tool == SignatureTool.pen) return;
    final r = radius + inkWidth / 2;
    final steps = math.max(1, ((to - from).distance / (radius / 2)).ceil());
    var changed = false;
    for (var i = 0; i <= steps; i++) {
      final center = Offset.lerp(from, to, i / steps)!;
      final next = <List<Offset>>[];
      for (final stroke in _strokes) {
        if (!_hit(stroke, center, r)) {
          next.add(stroke);
          continue;
        }
        changed = true;
        if (tool == SignatureTool.radiusEraser) {
          next.addAll(_clip(stroke, center, r));
        }
      }
      _strokes = next;
      if (isBlank) break;
    }
    if (changed) revision++;
  }
}
