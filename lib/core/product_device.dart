import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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
    return value != null && validProductDevice(value) ? value : fallback;
  } catch (_) {
    return fallback;
  }
}
