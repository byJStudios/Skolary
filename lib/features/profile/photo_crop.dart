import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:image/image.dart' as img;

import '../../shared/l10n/profile_ui_strings.dart';

/// Device-local, freely movable avatar editor. No photo bytes leave the device.
///
/// The displayed circle and the JPEG exporter use the same cover transform:
/// base cover scale * zoom, then an UNCLAMPED translation in viewport pixels.
class JStudiosV075PhotoCrop {
  const JStudiosV075PhotoCrop._();

  static Color suggestedBackground(Uint8List bytes) {
    final picture = img.decodeImage(bytes);
    if (picture == null) {
      throw const FormatException('Ungültiges Profilbild');
    }
    return _edgeColor(picture);
  }

  static Color _edgeColor(img.Image picture) {
    var red = 0.0;
    var green = 0.0;
    var blue = 0.0;
    var count = 0;
    // Sampling the border (not the face in the middle) produces a natural
    // extension for photos whose subject is surrounded by a coloured wall.
    for (var step = 0; step <= 24; step++) {
      final x = ((picture.width - 1) * step / 24).round();
      final y = ((picture.height - 1) * step / 24).round();
      for (final point in [
        picture.getPixel(x, 0),
        picture.getPixel(x, picture.height - 1),
        picture.getPixel(0, y),
        picture.getPixel(picture.width - 1, y),
      ]) {
        red += point.r.toDouble();
        green += point.g.toDouble();
        blue += point.b.toDouble();
        count++;
      }
    }
    return Color.fromARGB(
      255,
      (red / count).round().clamp(0, 255).toInt(),
      (green / count).round().clamp(0, 255).toInt(),
      (blue / count).round().clamp(0, 255).toInt(),
    );
  }

  /// Exports a 256x256 JPG with the same transform used by the live preview.
  /// Pixels outside the source image are filled, never silently clamped or
  /// replaced with a hardcoded black bar.
  static Uint8List crop(
    Uint8List bytes, {
    required double zoom,
    required Offset translation,
    required double viewportSize,
    Color? backgroundColor,
  }) {
    final source = img.decodeImage(bytes);
    if (source == null) {
      throw const FormatException('Ungültiges Bild');
    }
    if (viewportSize <= 0 ||
        !viewportSize.isFinite ||
        zoom <= 0 ||
        !zoom.isFinite ||
        !translation.dx.isFinite ||
        !translation.dy.isFinite) {
      throw ArgumentError('Ungültiger Bildausschnitt');
    }
    const outputSize = 256;
    final scale =
        math.max(viewportSize / source.width, viewportSize / source.height) *
        zoom;
    final background = backgroundColor ?? _edgeColor(source);
    final output = img.Image(width: outputSize, height: outputSize);
    final pixelViewportSize = viewportSize / outputSize;

    for (var y = 0; y < outputSize; y++) {
      final sourceY =
          source.height / 2 +
          (((y + 0.5) - outputSize / 2) * pixelViewportSize - translation.dy) /
              scale;
      for (var x = 0; x < outputSize; x++) {
        final sourceX =
            source.width / 2 +
            (((x + 0.5) - outputSize / 2) * pixelViewportSize -
                    translation.dx) /
                scale;
        if (sourceX >= 0 &&
            sourceY >= 0 &&
            sourceX < source.width &&
            sourceY < source.height) {
          final pixel = source.getPixel(
            sourceX.floor().clamp(0, source.width - 1),
            sourceY.floor().clamp(0, source.height - 1),
          );
          output.setPixelRgb(x, y, pixel.r, pixel.g, pixel.b);
        } else {
          output.setPixelRgb(
            x,
            y,
            (background.r * 255).round(),
            (background.g * 255).round(),
            (background.b * 255).round(),
          );
        }
      }
    }
    output.exif.clear();
    return Uint8List.fromList(img.encodeJpg(output, quality: 92));
  }

  /// Opens on a full screen route, so no nested profile edit dialogs overlap.
  static Future<Uint8List?> show(
    BuildContext context,
    Uint8List image, {
    String language = 'de',
  }) {
    return Navigator.of(context).push<Uint8List>(
      MaterialPageRoute<Uint8List>(
        fullscreenDialog: true,
        builder: (_) => _PhotoCropPage(image: image, language: language),
      ),
    );
  }
}

class _PhotoCropPage extends StatefulWidget {
  const _PhotoCropPage({required this.image, required this.language});

  final Uint8List image;
  final String language;

  @override
  State<_PhotoCropPage> createState() => _PhotoCropPageState();
}

class _PhotoCropPageState extends State<_PhotoCropPage> {
  ProfileUiStrings get _u => ProfileUiStrings(widget.language);
  static const _swatches = <Color>[
    Color(0xFFFFFFFF),
    Color(0xFF000000),
    Color(0xFF253342),
    Color(0xFFE9DDCE),
    Color(0xFF8EACB6),
  ];

  double _zoom = 1;
  Offset _offset = Offset.zero;
  final Map<int, Offset> _activePointers = <int, Offset>{};
  bool _busy = false;
  Color? _manualBackground;
  late final Color _automaticBackground;

  Color get _background => _manualBackground ?? _automaticBackground;

  @override
  void initState() {
    super.initState();
    _automaticBackground = JStudiosV075PhotoCrop.suggestedBackground(
      widget.image,
    );
  }

  Offset _centerOf(Iterable<Offset> positions) {
    var sum = Offset.zero;
    var count = 0;
    for (final position in positions) {
      sum += position;
      count++;
    }
    return count == 0 ? Offset.zero : sum / count.toDouble();
  }

  double _pointerSeparation(Map<int, Offset> positions) {
    if (positions.length < 2) {
      return 0;
    }
    final points = positions.values.take(2).toList();
    return (points[0] - points[1]).distance;
  }

  void _pointerMoved(PointerMoveEvent event, double viewportSize) {
    if (!_activePointers.containsKey(event.pointer)) {
      return;
    }
    final before = Map<int, Offset>.of(_activePointers);
    _activePointers[event.pointer] = event.localPosition;
    final oldCenter = _centerOf(before.values);
    final newCenter = _centerOf(_activePointers.values);
    final oldDistance = _pointerSeparation(before);
    final newDistance = _pointerSeparation(_activePointers);
    final factor = oldDistance > 1 && newDistance > 1
        ? newDistance / oldDistance
        : 1.0;
    final nextZoom = (_zoom * factor).clamp(0.25, 5.0).toDouble();
    final scaleChange = nextZoom / _zoom;
    final viewportCenter = Offset(viewportSize / 2, viewportSize / 2);
    setState(() {
      // Keep the content under the fingers stationary while zooming.
      _offset =
          newCenter -
          viewportCenter +
          (_offset - (oldCenter - viewportCenter)) * scaleChange;
      _zoom = nextZoom;
    });
  }

  Future<void> _save(double viewportSize) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      final jpg = JStudiosV075PhotoCrop.crop(
        widget.image,
        zoom: _zoom,
        translation: _offset,
        viewportSize: viewportSize,
        backgroundColor: _background,
      );
      if (mounted) {
        Navigator.of(context).pop(jpg);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _u.format(ProfileUiMessage.cropFailed, {'error': error}),
            ),
          ),
        );
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final viewport = math.min(340.0, math.max(180.0, screen.width - 56));

    return Scaffold(
      appBar: AppBar(title: Text(_u(ProfileUiMessage.crop))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _u(ProfileUiMessage.cropHint),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: RawGestureDetector(
                      key: const ValueKey('rc4-free-photo-pan'),
                      behavior: HitTestBehavior.opaque,
                      // An eager recognizer wins before the ancestor scroll view.
                      // The Listener below owns one-finger pan and two-finger zoom.
                      gestures: <Type, GestureRecognizerFactory>{
                        EagerGestureRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                              EagerGestureRecognizer
                            >(
                              () => EagerGestureRecognizer(),
                              (EagerGestureRecognizer instance) {},
                            ),
                      },
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (event) =>
                            _activePointers[event.pointer] =
                                event.localPosition,
                        onPointerMove: (event) =>
                            _pointerMoved(event, viewport),
                        onPointerUp: (event) =>
                            _activePointers.remove(event.pointer),
                        onPointerCancel: (event) =>
                            _activePointers.remove(event.pointer),
                        child: ClipOval(
                          child: SizedBox(
                            height: viewport,
                            width: viewport,
                            child: ColoredBox(
                              color: _background,
                              child: Transform.translate(
                                offset: _offset,
                                child: Transform.scale(
                                  scale: _zoom,
                                  child: Image.memory(
                                    widget.image,
                                    width: viewport,
                                    height: viewport,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    filterQuality: FilterQuality.high,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      const Icon(Icons.zoom_out_rounded),
                      Expanded(
                        child: Slider(
                          value: _zoom,
                          min: 0.25,
                          max: 5,
                          onChanged: (value) => setState(() => _zoom = value),
                        ),
                      ),
                      const Icon(Icons.zoom_in_rounded),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => setState(() {
                        _zoom = 1;
                        _offset = Offset.zero;
                      }),
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: Text(_u(ProfileUiMessage.resetCrop)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _u(ProfileUiMessage.background),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 9),
                  Text(
                    _u(ProfileUiMessage.backgroundHint),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('rc4-background-auto'),
                        label: Text(_u(ProfileUiMessage.automatic)),
                        avatar: CircleAvatar(
                          backgroundColor: _automaticBackground,
                          radius: 10,
                        ),
                        selected: _manualBackground == null,
                        onSelected: (_) =>
                            setState(() => _manualBackground = null),
                      ),
                      for (final swatch in _swatches)
                        Tooltip(
                          message: _u(ProfileUiMessage.chooseBackground),
                          child: InkWell(
                            onTap: () =>
                                setState(() => _manualBackground = swatch),
                            borderRadius: BorderRadius.circular(32),
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: CircleAvatar(
                                radius: 19,
                                backgroundColor: swatch,
                                child: _manualBackground == swatch
                                    ? Icon(
                                        Icons.check_rounded,
                                        color: swatch.computeLuminance() > 0.5
                                            ? Colors.black
                                            : Colors.white,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  FilledButton.icon(
                    key: const ValueKey('rc4-photo-crop-confirm'),
                    onPressed: _busy ? null : () => _save(viewport),
                    icon: const Icon(Icons.crop_rounded),
                    label: Text(
                      _busy
                          ? _u(ProfileUiMessage.processing)
                          : _u(ProfileUiMessage.applyCrop),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: Text(_u(ProfileUiMessage.cancel)),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _u(ProfileUiMessage.localProcessing),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
