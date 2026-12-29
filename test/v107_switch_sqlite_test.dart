import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/product_analytics_choice.dart';
import 'package:schul_manager_2/features/profile/analytics_choice_dialog.dart';

void main() {
  testWidgets(
    'b107 switch uses verified Worker HTTP and persistent SQLite across restarts',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final temp = Directory.systemTemp.createTempSync('skolary-synthetic-');
      addTearDown(() => temp.deleteSync(recursive: true));
      String bridge(String payload) {
        final result = Process.runSync('node', [
          'scripts/analytics-switch-fixture.mjs',
          temp.path,
          payload,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        return result.stdout.toString().trim();
      }

      final jwt = bridge('init');
      final replies = <String>[];
      final transport = ProductAnalyticsChoiceTransport(
        endpoint: Uri.parse(
          'https://skolary-pilot-authority.julianschmitz19.workers.dev/v1/analytics/preference',
        ),
        active: () => true,
        token: () async => jwt,
        client: MockClient((request) async {
          final data = jsonEncode({
            'url': request.url.toString(),
            'headers': request.headers,
            'method': request.method,
            'body': request.body,
          });
          final reply = bridge(base64Encode(utf8.encode(data)));
          replies.add(jsonDecode(request.body)['action'] as String);
          return http.Response(reply, 200);
        }),
      );
      ProductAnalyticsChoiceController open() =>
          ProductAnalyticsChoiceController(
            accountScope: 'b' * 64,
            request: transport.request,
            active: () => true,
            foreground: () => true,
            noticeVersion: 2,
          );
      await tester.pumpWidget(const SizedBox.shrink());
      var c = open();
      await tester.runAsync(() => c.refresh());
      expect(c.choice?.enabled, true);
      await tester.runAsync(() => c.change(true, allowDetails: true));
      expect(c.detailsAllowed, true);
      final grant = c.choice!.grant;
      Future<void> mount(String language) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [
                  AnalyticsSettingsTile(controller: c, language: language),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final toggle = find.byKey(const ValueKey('about-analytics-switch'));
      await mount('de');
      await tester.runAsync(() async {
        await tester.tap(toggle);
        for (var n = 0; c.busy && n < 100; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(c.choice?.enabled, false);
      expect(c.choice?.grant, grant);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
      c = open();
      await tester.runAsync(() => c.refresh());
      expect(c.choice?.enabled, false);
      await mount('de');
      await tester.runAsync(() async {
        await tester.tap(toggle);
        for (var n = 0; c.busy && n < 100; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(c.choice?.enabled, true);
      expect(c.detailsAllowed, true);
      expect(c.choice?.grant, grant);
      expect(replies, ['get', 'set', 'get', 'toggle', 'get', 'toggle']);
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
      for (final lang in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
        await mount(lang);
        expect(
          find.textContaining('jstudios.development@gmail.com'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('analytics-email-request')),
          findsOneWidget,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );
}
