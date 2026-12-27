import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';
import 'package:schul_manager_2/shared/design/workspace_header.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/features/onboarding/legal_acceptance_dialog.dart';

import 'windows_design_preview.dart' as preview;

void main() {
  testWidgets('native preview retains the current settings page on resize', (
    tester,
  ) async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(780, 540));
    preview.main();
    await tester.pumpAndSettle();
    final appearance = find.byKey(const ValueKey('settings-appearance'));
    await tester.ensureVisible(appearance);
    await tester.tap(appearance);
    await tester.pumpAndSettle();
    for (final size in [const Size(1920, 1080), const Size(780, 540)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-glass')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Appearance controls change header immediately across themes', (
    tester,
  ) async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    preview.runGlassFixture();
    await tester.pumpAndSettle();
    for (final mode in ['Dark', 'OLED', 'Light']) {
      await tester.tap(find.text(mode));
      await tester.pumpAndSettle();

      final viewport = find.byKey(const ValueKey('v0491-settings-scroll'));
      final position = tester
          .widget<SingleChildScrollView>(viewport)
          .controller!;
      position.jumpTo(620);
      await tester.pumpAndSettle();
      final filter = find.descendant(
        of: find.byType(HeaderGlass),
        matching: find.byType(BackdropFilter),
      );
      final slider = find.byKey(const ValueKey('v044-glass-blur'));
      final toggle = find.byKey(const ValueKey('v044-glass-enabled'));
      final bounds = tester.getRect(find.byType(AppBar));
      for (final strength in [2.0, 10.0, 26.0, 28.0, 30.0]) {
        tester.widget<Slider>(slider).onChanged!(strength);
        await tester.pump();
        expect(
          tester.widget<BackdropFilter>(filter).filter,
          equals(JStudiosBlurFilters.forSigma(strength * .55)),
        );
        expect(tester.getRect(filter), bounds);
        expect(position.offset, 620);
      }
      tester.widget<Slider>(slider).onChanged!(0);
      await tester.pump();
      expect(filter, findsNothing);
      tester.widget<Slider>(slider).onChanged!(18);
      await tester.pump();
      expect(filter, findsOneWidget);
      tester.widget<SwitchListTile>(toggle).onChanged!(false);
      await tester.pump();
      expect(filter, findsNothing);
      expect(tester.getRect(find.byType(AppBar)), bounds);
      tester.widget<SwitchListTile>(toggle).onChanged!(true);
      await tester.pump();
      expect(filter, findsOneWidget);
      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(filter, findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Windows preview retains controls through legal reader and theme changes',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      const channel = MethodChannel('jstudios/skolary/windows_caption');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'configure' ? false : null;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final previous = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      preview.runGlassFixture();
      await tester.pumpAndSettle();
      final caption = find.byKey(const ValueKey('windows-caption-controls'));
      final rect = tester.getRect(caption);
      expect(rect.topRight, const Offset(1280, 0));
      final sidebar = find.byKey(const ValueKey('v0491-fixed-categories'));
      final before = tester.getRect(sidebar);
      final scroll = find.byKey(const ValueKey('v0491-settings-scroll'));
      final controller = tester
          .widget<SingleChildScrollView>(scroll)
          .controller!;
      controller.jumpTo(120);
      await tester.pumpAndSettle();
      expect(tester.getRect(sidebar), before);
      expect(
        tester.getRect(find.byKey(const ValueKey('workspace-header-blur'))),
        tester.getRect(find.byType(AppBar)),
      );
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rechtsdialog testen'));
      await tester.pumpAndSettle();
      expect(find.byType(LegalAcceptanceDialog), findsOneWidget);
      expect(tester.getRect(caption), rect);
      await tester.tap(find.byKey(const ValueKey('legal-open-terms')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('legal-document-scroll')),
        findsOneWidget,
      );
      expect(tester.getRect(caption), rect);
      await tester.tap(find.byTooltip('Maximize'));
      await tester.pumpAndSettle();
      expect(calls, contains('maximize'));
      expect(calls, isNot(contains('disable')));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: kIsWeb,
  );
}
