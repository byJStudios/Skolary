import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_analytics_panel.dart';

ProductAnalyticsSummary fixture({int days = 7}) {
  final points = [
    for (var i = 0; i < days; i++)
      {
        'day': 20833 - days + 1 + i,
        'users': i % 3 + 1,
        'opens': (i % 3 + 1) * 2,
      },
  ];
  return ProductAnalyticsSummary.fromJson({
    'v': 2,
    'days': days,
    'activeAccounts': 3,
    'installations': 5,
    'counts': {
      for (final metric in ProductMetric.values)
        metric.name: switch (metric) {
          ProductMetric.opens => points.fold<int>(0, (n, p) => n + p['opens']!),
          ProductMetric.calendar => 18,
          ProductMetric.grades => 9,
          ProductMetric.absences => 4,
          ProductMetric.syncOk => 8,
          ProductMetric.updateOk => 6,
          ProductMetric.syncError => 1,
          _ => 0,
        },
    },
    'byPlatform': [
      {'platform': 'android', 'installations': 3},
      {'platform': 'windows', 'installations': 1},
      {'platform': 'web', 'installations': 1},
    ],
    'byBuild': [
      {'build': 90, 'installations': 4},
      {'build': 89, 'installations': 2},
    ],
    'otherBuilds': 0,
    'daily': points,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const fonts = String.fromEnvironment('SKOLARY_SYNTHETIC_OWNER_FONTS');
  const output = String.fromEnvironment('SKOLARY_SYNTHETIC_OWNER_SCREENSHOTS');
  if (fonts.isNotEmpty) {
    setUpAll(() async {
      final loader = FontLoader('Roboto');
      for (final name in [
        'roboto-regular.ttf',
        'roboto-medium.ttf',
        'roboto-bold.ttf',
      ]) {
        loader.addFont(
          Future.value(
            ByteData.sublistView(File('$fonts/$name').readAsBytesSync()),
          ),
        );
      }
      await loader.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('$fonts/materialicons-regular.otf').readAsBytesSync(),
            ),
          ),
        );
      await icons.load();
    });
  }
  test('90-day aggregate preserves distinct users and validates totals', () {
    final summary = fixture(days: 90);
    expect(summary.activeAccounts, 3);
    expect(summary.installations, 5);
    expect(summary.daily.length, 90);
    expect(summary.daily.last.day, 20833);
    expect(
      productDeviceDisplayName('Samsung SM-S938B', ProductPlatform.android),
      'Galaxy S25 Ultra',
    );
    expect(
      productDeviceDisplayName('Unmapped Device', ProductPlatform.android),
      'Unmapped Device',
    );
  });
  for (final size in [
    const Size(360, 780),
    const Size(800, 1100),
    const Size(1440, 900),
  ]) {
    testWidgets('dashboard and multi-installation details at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      final account = ProductAnalyticsAccount.fromJson({
        'email': 'synthetic@example.invalid',
        'oid': '11111111-1111-4111-8111-111111111111',
        'installations': 3,
        'opens': 12,
        'lastDay': 20833,
      });
      final devices = [
        for (final (platform, model, channel) in [
          ('android', 'Samsung SM-S938B', 'owner'),
          ('android', 'Samsung SM-S938B', 'public'),
          ('web', 'Chrome / Windows', 'pwa'),
        ])
          ProductAnalyticsDevice.fromJson({
            'platform': platform,
            'device': model,
            'channel': channel,
            'build': 90,
            'lastDay': 20833,
            'counts': {
              for (final metric in ProductMetric.values)
                metric.name: metric == ProductMetric.opens ? 4 : 0,
            },
          }),
      ];
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 950),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        ProductAnalyticsPanel(summary: fixture(days: 90)),
                        ProductAnalyticsAccountsPanel(
                          accounts: [account],
                          days: 90,
                          load: (_) async =>
                              (name: 'Synthetic Student', devices: devices),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Aktive Nutzer'), findsOneWidget);
      expect(find.text('Aktive Installationen'), findsOneWidget);
      expect(find.text('Aktivitätsverlauf'), findsOneWidget);
      expect(tester.takeException(), isNull);
      Future<void> capture(String label) async {
        if (output.isEmpty) return;
        final width = size.width.toInt();
        await tester.runAsync(() async {
          final render =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await render.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File('$output/$label-$width.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      await capture('Dashboard');
      final chip = find.widgetWithText(ChoiceChip, 'Öffnungen');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.textContaining('6 Öffnungen'), findsOneWidget);
      final entry = find.text('synthetic@example.invalid');
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Student'), findsOneWidget);
      expect(find.textContaining('Galaxy S25 Ultra'), findsNWidgets(2));
      expect(find.textContaining('Chrome / Windows'), findsOneWidget);
      await tester.ensureVisible(find.textContaining('Chrome / Windows'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture('Devices');
    });
  }
}
