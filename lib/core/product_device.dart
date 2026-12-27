import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter/services.dart';

import 'app_version.dart';
import 'product_diagnostics.dart';
import 'product_analytics.dart';
import 'product_device_stub.dart'
    if (dart.library.js_interop) 'product_device_web.dart'
    as browser;

Future<String> readProductDevice(ProductPlatform platform) async {
  if (kIsWeb) return browser.browserDevice();
  final fallback = platform == ProductPlatform.android
      ? 'Android'
      : 'Windows-PC';
  try {
    final value = await const MethodChannel('jstudios/skolary/product_device')
        .invokeMethod<String>('model')
        .timeout(const Duration(seconds: 2));
    if (value == null || !validProductDevice(value)) return fallback;
    return platform == ProductPlatform.windows
        ? windowsProductLabel(value)
        : value;
  } catch (_) {
    return fallback;
  }
}

class ProductDiagnosticsReader {
  ProductDiagnosticsReader(this.platform);
  final ProductPlatform platform;
  Future<Map<String, Object?>>? _hardware;

  Future<Map<String, Object?>> _native() async {
    try {
      return await const MethodChannel('jstudios/skolary/product_device')
              .invokeMapMethod<String, Object?>('diagnostics')
              .timeout(const Duration(seconds: 2)) ??
          {};
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, Object>> read() async {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    final data = <String, Object?>{
      if (platform == ProductPlatform.web)
        ...browser.browserDiagnostics()
      else
        ...await (_hardware ??= _native()),
      'version': JStudiosAppVersion.name,
      if (view != null) ...{
        'width': (view.physicalSize.width / view.devicePixelRatio).round(),
        'height': (view.physicalSize.height / view.devicePixelRatio).round(),
        'scale100': (view.devicePixelRatio * 100).round(),
        if (platform != ProductPlatform.web) ...{
          'screenWidth': view.display.size.width.round(),
          'screenHeight': view.display.size.height.round(),
          'hz': view.display.refreshRate.round(),
        },
        for (final f in view.displayFeatures)
          if (f.state != ui.DisplayFeatureState.unknown)
            'posture': f.state == ui.DisplayFeatureState.postureHalfOpened
                ? 'halfOpened'
                : 'flat',
      },
    };
    return {
      for (final e in data.entries)
        if (validDiagnostic(e.key, e.value)) e.key: e.value!,
    };
  }
}
