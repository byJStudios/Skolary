import 'dart:js_interop';

import 'product_device_classification.dart';

@JS('navigator.userAgent')
external JSString get _userAgent;

@JS('navigator.platform')
external JSString? get _platform;

@JS('navigator.maxTouchPoints')
external JSNumber? get _maxTouchPoints;

@JS('navigator.standalone')
external JSBoolean? get _appleStandalone;

@JS('window')
external _BrowserWindow get _window;

extension type _BrowserWindow(JSObject _) implements JSObject {
  external _DisplayMode matchMedia(JSString query);
}

extension type _DisplayMode(JSObject _) implements JSObject {
  external JSBoolean get matches;
}

String browserDevice() {
  bool? standalone;
  try {
    standalone =
        (_appleStandalone?.toDart ?? false) ||
        _window.matchMedia('(display-mode: standalone)'.toJS).matches.toDart;
  } catch (_) {
    // Optional browser capability; preserve unknown instead of guessing.
  }
  return classifyProductBrowser(
    _userAgent.toDart,
    navigatorPlatform: _platform?.toDart ?? '',
    maxTouchPoints: _maxTouchPoints?.toDartInt ?? 0,
    standalone: standalone,
  );
}

@JS('navigator.hardwareConcurrency')
external JSNumber? get _cores;
@JS('navigator.deviceMemory')
external JSNumber? get _memory;
@JS('screen.width')
external JSNumber? get _screenWidth;
@JS('screen.height')
external JSNumber? get _screenHeight;
@JS('navigator.serviceWorker')
external _Workers? get _workers;

extension type _Workers(JSObject _) implements JSObject {
  external JSObject? get controller;
}

Map<String, Object?> browserDiagnostics() {
  final result = <String, Object?>{};
  void read(String key, Object? Function() get) {
    try {
      result[key] = get();
    } catch (_) {
      /* restricted browser */
    }
  }

  read('cores', () => _cores?.toDartInt);
  read('ramMiB', () => ((_memory?.toDartDouble ?? 0) * 1024).round());
  read('screenWidth', () => _screenWidth?.toDartInt);
  read('screenHeight', () => _screenHeight?.toDartInt);
  read(
    'touch',
    () => _maxTouchPoints == null ? null : _maxTouchPoints!.toDartInt > 0,
  );
  read('worker', () => _workers == null ? null : _workers!.controller != null);
  read('browserMajor', () {
    final ua = _userAgent.toDart;
    for (final pattern in [
      'Edg(?:A|iOS)?',
      'SamsungBrowser',
      'Firefox',
      'FxiOS',
      'Chrome',
      'CriOS',
      'Version',
    ]) {
      final match = RegExp(
        '$pattern/([0-9]+)',
        caseSensitive: false,
      ).firstMatch(ua);
      if (match != null) return int.tryParse(match[1]!);
    }
    return null;
  });
  return result;
}
