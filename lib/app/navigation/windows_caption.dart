import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Keep native hit testing and window controls outside the Navigator.
Widget windowsCaptionBuilder(
  BuildContext context,
  Widget? child, {
  double uiScale = 1,
}) {
  final content = child ?? const SizedBox.shrink();
  if (!WindowsCaptionFrame.supported) return content;
  return _WindowOverlay(
    child: WindowsCaptionFrame(uiScale: uiScale, child: content),
  );
}

/// The workspace can reserve native-sized controls even when Flutter content
/// is independently scaled. Modal overlays retain the underlying page title.
class WindowsCaptionTitle extends StatefulWidget {
  const WindowsCaptionTitle({super.key, required this.child});
  final Widget child;

  static double minimumHeight(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CaptionInset>()?.height ?? 0;

  static double inset(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CaptionInset>()?.width ?? 0;

  @override
  State<WindowsCaptionTitle> createState() => _WindowsCaptionTitleState();
}

class _CaptionInset extends InheritedWidget {
  const _CaptionInset({
    required this.width,
    required this.height,
    required super.child,
  });
  final double width, height;

  @override
  bool updateShouldNotify(_CaptionInset oldWidget) =>
      oldWidget.width != width || oldWidget.height != height;
}

class _WindowsCaptionTitleState extends State<WindowsCaptionTitle> {
  _WindowsCaptionFrameState? owner;

  @override
  Widget build(BuildContext context) {
    owner = context.findAncestorStateOfType<_WindowsCaptionFrameState>();
    final active = TickerMode.valuesOf(context).enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject();
      if (active && box is RenderBox && box.attached && box.hasSize) {
        final left = box.localToGlobal(Offset.zero).dx;
        final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
        owner?._setTitle(this, (left, right));
      } else {
        owner?._setTitle(this, null);
      }
    });
    return widget.child;
  }

  @override
  void dispose() {
    final frame = owner;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => frame?._setTitle(this, null),
    );
    super.dispose();
  }
}

// Caption tooltips need an overlay even when no route has been pushed yet.
class _WindowOverlay extends StatefulWidget {
  const _WindowOverlay({required this.child});
  final Widget child;

  @override
  State<_WindowOverlay> createState() => _WindowOverlayState();
}

class _WindowOverlayState extends State<_WindowOverlay> {
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(_WindowOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class WindowsCaptionFrame extends StatefulWidget {
  const WindowsCaptionFrame({
    super.key,
    required this.child,
    required this.uiScale,
  });
  final Widget child;
  final double uiScale;

  static Future<void> prepare() async {
    if (!supported) return;
    try {
      await _WindowsCaptionFrameState._channel.invokeMethod<bool>(
        'prepareCaption',
      );
    } on MissingPluginException {
      // Non-runner embeddings retain the normal post-layout configuration.
    } on PlatformException {
      // The first measured configure call will select the native fallback.
    }
  }

  // The runner can still be hidden while Flutter finishes a restore.
  // Request one frame from both sides of the embedding, never a resize.
  static Future<void> refreshSessionFrame() async {
    if (!supported) return;
    final binding = WidgetsBinding.instance;
    if (binding.lifecycleState == AppLifecycleState.paused ||
        binding.lifecycleState == AppLifecycleState.detached) {
      return;
    }
    binding.scheduleForcedFrame();
    try {
      await _WindowsCaptionFrameState._channel.invokeMethod<void>(
        'sessionFrame',
      );
    } on MissingPluginException {
      // A test embedding may have no native caption handler.
    } on PlatformException {
      // Flutter's frame request above is independent of native chrome.
    }
  }

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  State<WindowsCaptionFrame> createState() => _WindowsCaptionFrameState();
}

class _WindowsCaptionFrameState extends State<WindowsCaptionFrame>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('jstudios/skolary/windows_caption');
  final _drag = GlobalKey(), _maximize = GlobalKey();
  // A restored workspace can replace the login MaterialApp in the same frame.
  // Never restore WS_CAPTION under a newly mounted caption.
  static _WindowsCaptionFrameState? _owner;
  bool _queued = false, _configured = false, _maximized = false;
  bool _available = true;
  List<int>? _last;
  _WindowsCaptionTitleState? _title;
  (double, double)? _span;

  void _setTitle(_WindowsCaptionTitleState source, (double, double)? span) {
    if (!mounted || (span == null && source != _title)) return;
    _title = span == null ? null : source;
    if (_span != span) setState(() => _span = span);
  }

  @override
  void initState() {
    super.initState();
    if (WindowsCaptionFrame.supported) _owner = this;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() {
    _last = null;
    _schedule();
  }

  List<int>? _rect(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final ratio = View.of(context).devicePixelRatio;
    final a = box.localToGlobal(Offset.zero) * ratio;
    final b = box.localToGlobal(box.size.bottomRight(Offset.zero)) * ratio;
    return [a.dx.round(), a.dy.round(), b.dx.round(), b.dy.round()];
  }

  void _schedule() {
    if (_queued || !WindowsCaptionFrame.supported || !_available) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _queued = false;
      if (!mounted) return;
      final drag = _rect(_drag), max = _rect(_maximize);
      if (drag == null || max == null) {
        _disable();
        return;
      }
      final theme = Theme.of(context);
      final stroke = theme.colorScheme.outline;
      final border =
          (stroke.r * 255).round() |
          ((stroke.g * 255).round() << 8) |
          ((stroke.b * 255).round() << 16);
      final rects = [
        ...drag,
        ...max,
        border,
        theme.brightness == Brightness.dark ? 1 : 0,
      ];
      if (_configured && listEquals(rects, _last)) return;
      _last = rects;
      _configured = true;
      try {
        final state = await _channel.invokeMethod<bool>('configure', rects);
        if (mounted && state != null && state != _maximized) {
          setState(() => _maximized = state);
        }
      } on PlatformException {
        _fallback();
      } on MissingPluginException {
        _fallback();
      }
    });
  }

  void _fallback() {
    _disable();
    if (mounted && _available) setState(() => _available = false);
  }

  void _disable() {
    if (!_configured || _owner != this) return;
    _configured = false;
    _last = null;
    unawaited(_channel.invokeMethod<void>('disable').catchError((Object _) {}));
  }

  Future<void> _command(String command) async {
    try {
      await _channel.invokeMethod<void>(command);
      _last = null;
      _schedule();
    } on PlatformException {
      _fallback();
    } on MissingPluginException {
      _fallback();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disable();
    if (_owner == this) _owner = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = WindowsCaptionFrame.supported && _available;
    _schedule();
    if (!visible) return widget.child;
    final labels = MaterialLocalizations.of(context);
    Widget button(String action, IconData icon, String label, {Key? key}) =>
        SizedBox(
          key: key,
          width: 42,
          height: 36,
          child: IconButton(
            tooltip: label,
            style: IconButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              backgroundColor: Colors.transparent,
              hoverColor: action == 'close'
                  ? const Color(0xffc42b1c)
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            padding: EdgeInsets.zero,
            iconSize: 14,
            onPressed: () => _command(action),
            icon: Icon(icon),
          ),
        );
    final language = Localizations.localeOf(context).languageCode;
    final titles = switch (language) {
      'de' => ['Minimieren', 'Maximieren', 'Wiederherstellen'],
      'ru' => ['Свернуть', 'Развернуть', 'Восстановить'],
      'pl' => ['Minimalizuj', 'Maksymalizuj', 'Przywróć'],
      'tr' => ['Simge durumuna küçült', 'Ekranı kapla', 'Geri yükle'],
      'uk' => ['Згорнути', 'Розгорнути', 'Відновити'],
      _ => ['Minimize', 'Maximize', 'Restore'],
    };
    final controls = Row(
      key: const ValueKey('windows-caption-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        button('minimize', Icons.remove, titles[0]),
        const SizedBox(width: 2),
        button(
          'maximize',
          _maximized ? Icons.filter_none : Icons.crop_square,
          titles[_maximized ? 2 : 1],
          key: _maximize,
        ),
        const SizedBox(width: 2),
        button('close', Icons.close, labels.closeButtonTooltip),
      ],
    );
    const controlsWidth = 3 * 42.0 + 2 * 2;
    final span = _span;
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.only(top: span == null ? 36 : 0),
          child: _CaptionInset(
            width: controlsWidth / widget.uiScale,
            height: 36 / widget.uiScale,
            child: widget.child,
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 36,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (span == null)
                ColoredBox(color: Theme.of(context).colorScheme.surface),
              Row(
                textDirection: TextDirection.ltr,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, bounds) {
                        final left = (span?.$1 ?? 0.0).clamp(
                          0.0,
                          bounds.maxWidth,
                        );
                        final right = (span?.$2 ?? bounds.maxWidth).clamp(
                          left,
                          bounds.maxWidth,
                        );
                        return Padding(
                          padding: EdgeInsets.only(
                            left: left,
                            right: bounds.maxWidth - right,
                          ),
                          child: SizedBox.expand(key: _drag),
                        );
                      },
                    ),
                  ),
                  Material(type: MaterialType.transparency, child: controls),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
