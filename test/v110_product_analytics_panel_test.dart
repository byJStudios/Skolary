import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_analytics_panel.dart';

void main() {
  const source = String.fromEnvironment('SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY');
  ProductAnalyticsSummary summary() => ProductAnalyticsSummary.fromJson(
    source.isNotEmpty
        ? jsonDecode(File(source).readAsStringSync()) as Map<String, dynamic>
        : {
            'v': 1,
            'days': 7,
            'installations': 1,
            'counts': {
              for (final metric in ProductMetric.values)
                metric.name: metric == ProductMetric.opens ? 3 : 0,
            },
            'byPlatform': [
              {'platform': 'android', 'installations': 1},
            ],
            'byBuild': [
              {'build': 85, 'installations': 1},
            ],
            'otherBuilds': 0,
          },
  );
  test('strict summary rejects injected fields', () {
    expect(
      () => ProductAnalyticsSummary.fromJson({
        'email': 'private@example.invalid',
      }),
      throwsFormatException,
    );
  });
  for (final size in [
    const Size(360, 780),
    const Size(800, 1100),
    const Size(1440, 900),
  ]) {
    testWidgets('summary renders without overflow at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = summary();
      expect(model.installations, 1);
      expect(model.counts[ProductMetric.opens], 3);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 950),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ProductAnalyticsPanel(summary: model),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Product Analytics'), findsOneWidget);
      expect(find.text('Aktive Installationen'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('b85'));
      await tester.pumpAndSettle();
      expect(find.text('Android'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
