import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:image/image.dart' as img;

import 'signature_drawing.dart';
import 'signature_vault_codec.dart';

/// Software rasterization avoids GPU readback of transparent render targets.
class SignatureRaster {
  static img.Image _decode(Uint8List original) {
    SignatureVaultSnapshot.validatePng(original);
    final decoded = img.decodePng(original);
    if (decoded == null ||
        !SignatureVaultSnapshot.supportedDimensions(
          decoded.width,
          decoded.height,
        )) {
      throw const FormatException('S01');
    }
    return decoded;
  }

  /// Classify existing bytes without changing them or allocating a preview.
  static bool isSuspicious(Uint8List original) => _inspect(_decode(original));

  /// Independently decode and composite a display-only copy.
  static ({Uint8List png, bool suspicious}) preview(Uint8List original) {
    final decoded = _decode(original);
    final display = img.Image(
      width: decoded.width,
      height: decoded.height,
      numChannels: 3,
    );
    final suspicious = _inspect(decoded, display: display);
    return (
      png: Uint8List.fromList(img.encodePng(display)),
      suspicious: suspicious,
    );
  }

  static bool _inspect(img.Image decoded, {img.Image? display}) {
    var colored = 0, dark = 0, unexpected = 0;
    for (final p in decoded) {
      final a = p.aNormalized;
      final r = ((1 - a + p.rNormalized * a) * 255).round().clamp(0, 255);
      final g = ((1 - a + p.gNormalized * a) * 255).round().clamp(0, 255);
      final b = ((1 - a + p.bNormalized * a) * 255).round().clamp(0, 255);
      display?.setPixelRgb(p.x, p.y, r, g, b);
      final low = math.min(r, math.min(g, b)),
          high = math.max(r, math.max(g, b));
      if (low < 230) dark++;
      if (high - low > 35) {
        colored++;
        // Historical neutral ink is allowed. Colored pixels should follow
        // the blue-to-white compositing ramp, allowing rounding/antialiasing.
        final t = (255 - r) / 219;
        if ((g - (255 - 160 * t)).abs() > 18 ||
            (b - (255 - 87 * t)).abs() > 18) {
          unexpected++;
        }
      }
    }
    final pixels = decoded.width * decoded.height;
    // Dense neutral UI fragments can be wrong without containing colored
    // noise. This remains a review signal, not a reason to delete data.
    return dark > pixels * .25 ||
        (unexpected > pixels * .01 && unexpected > colored * .15);
  }

  static Uint8List? encode(SignatureDrawing drawing, {int scale = 1}) {
    if (scale != 1 && scale != 3) {
      throw ArgumentError.value(scale, 'scale', 'Expected 1 or 3');
    }
    if (drawing.isBlank) return null;
    final width = 680 * scale, height = 200 * scale;
    final bitmap = img.Image(width: width, height: height, numChannels: 4);
    final radius = SignatureDrawing.inkWidth * scale / 2;

    void segment(Offset start, Offset end) {
      final a = start * scale.toDouble(), b = end * scale.toDouble();
      final dx = b.dx - a.dx, dy = b.dy - a.dy;
      final length2 = dx * dx + dy * dy;
      final left = math.max(0, (math.min(a.dx, b.dx) - radius - 1).floor());
      final right = math.min(
        width - 1,
        (math.max(a.dx, b.dx) + radius + 1).ceil(),
      );
      final top = math.max(0, (math.min(a.dy, b.dy) - radius - 1).floor());
      final bottom = math.min(
        height - 1,
        (math.max(a.dy, b.dy) + radius + 1).ceil(),
      );
      for (var y = top; y <= bottom; y++) {
        var rowLeft = left, rowRight = right;
        if (dy.abs() > 0.000001) {
          final t0 = ((y - radius - a.dy) / dy).clamp(0.0, 1.0);
          final t1 = ((y + 1 + radius - a.dy) / dy).clamp(0.0, 1.0);
          final x0 = a.dx + dx * t0, x1 = a.dx + dx * t1;
          rowLeft = math.max(left, (math.min(x0, x1) - radius - 1).floor());
          rowRight = math.min(right, (math.max(x0, x1) + radius + 1).ceil());
        }
        for (var x = rowLeft; x <= rowRight; x++) {
          final px = x + .5 - a.dx, py = y + .5 - a.dy;
          final t = length2 == 0
              ? 0.0
              : ((px * dx + py * dy) / length2).clamp(0.0, 1.0);
          final ex = px - t * dx, ey = py - t * dy;
          final distance = math.sqrt(ex * ex + ey * ey);
          final alpha = ((radius + .5 - distance).clamp(0.0, 1.0) * 255)
              .round();
          if (alpha > bitmap.getPixel(x, y).a) {
            bitmap.setPixelRgba(x, y, 0x24, 0x5f, 0xa8, alpha);
          }
        }
      }
    }

    for (final stroke in drawing.strokes) {
      if (stroke.length == 1) segment(stroke.first, stroke.first);
      for (var i = 1; i < stroke.length; i++) {
        segment(stroke[i - 1], stroke[i]);
      }
    }
    final bytes = Uint8List.fromList(img.encodePng(bitmap));
    // New captures must reproduce the CPU raster exactly. Never commit a
    // structurally valid but semantically different PNG.
    final decoded = _decode(bytes);
    if (decoded.width != width || decoded.height != height) {
      throw const FormatException('S03');
    }
    for (final p in decoded) {
      final expected = bitmap.getPixel(p.x, p.y);
      if (p.a != expected.a ||
          (p.a != 0 &&
              (p.r != expected.r || p.g != expected.g || p.b != expected.b))) {
        throw const FormatException('S03');
      }
    }
    return bytes;
  }
}
