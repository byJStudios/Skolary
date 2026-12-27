import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_analytics_panel.dart';

void main() {
  test('Windows firmware placeholders do not replace genuine models', () {
    for (final name in [
      ' System Product Name ',
      'ASUS System Product Name',
      'Default string',
      'To Be Filled By O.E.M.',
      'System manufacturer',
    ]) {
      expect(
        productDeviceDisplayName(name, ProductPlatform.windows),
        'Windows-PC',
      );
    }
    expect(
      productDeviceDisplayName('Surface Pro', ProductPlatform.windows),
      'Surface Pro',
    );
  });
  test('web device labels distinguish installed PWA and browser tabs', () {
    expect(
      productDeviceDisplayName(
        'WebKit / iPhone / iOS / Installed',
        ProductPlatform.web,
      ),
      'WebKit / iPhone / iOS · Installiert',
    );
    expect(
      productDeviceDisplayName('Safari / iPadOS / Tab', ProductPlatform.web),
      'Safari / iPadOS · Browser-Tab',
    );
    expect(
      productDeviceDisplayName('Safari / iOS', ProductPlatform.web),
      'Safari / iOS',
    );
    expect(
      productDeviceDisplayName('Samsung SM-S938B', ProductPlatform.android),
      'Galaxy S25 Ultra',
    );
  });

  test('web device icons remain coarse and platform aware', () {
    expect(
      productDeviceIcon('Safari / iPadOS / Installed', ProductPlatform.web),
      Icons.tablet_mac,
    );
    expect(
      productDeviceIcon('WebKit / iPhone / iOS / Tab', ProductPlatform.web),
      Icons.phone_iphone,
    );
    expect(
      productDeviceIcon('Chrome / Windows / Installed', ProductPlatform.web),
      Icons.computer,
    );
    expect(productDeviceIcon(null, ProductPlatform.web), Icons.language);
  });
}
