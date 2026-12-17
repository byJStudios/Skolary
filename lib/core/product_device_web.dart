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
