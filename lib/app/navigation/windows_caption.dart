import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Native integration is opt-in by the visible Windows workspace header.
/// Other routes retain the standard frame, including blocking dialogs.
class WindowsCaptionFrame extends StatefulWidget {
  const WindowsCaptionFrame({super.key, required this.builder});
  final Widget Function(BuildContext, GlobalKey?, Widget?) builder;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  State<WindowsCaptionFrame> createState() => _WindowsCaptionFrameState();
}

class _WindowsCaptionFrameState extends State<WindowsCaptionFrame>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('jstudios/skolary/windows_caption');
  final _drag = GlobalKey(), _maximize = GlobalKey();
  bool _queued = false, _configured = false, _maximized = false;
  bool _available = true;
  List<int>? _last;

  @override
  void initState() {
    super.initState();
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
      if (!(ModalRoute.isCurrentOf(context) ?? true) ||
          drag == null ||
          max == null) {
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
    if (!_configured) return;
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        WindowsCaptionFrame.supported &&
        _available &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _schedule();
    if (!visible) return widget.builder(context, null, null);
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
    return widget.builder(
      context,
      _drag,
      Row(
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
          const SizedBox(width: 24),
        ],
      ),
    );
  }
}
