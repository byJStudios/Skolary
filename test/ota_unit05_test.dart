import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/design/wavy_progress_indicator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/core/updates/ota_panel_model.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';
import 'package:schul_manager_2/core/updates/ota_workspace_coordinator.dart';
import 'package:schul_manager_2/features/settings/ota_workspace_host_native.dart';

import 'package:cryptography/cryptography.dart';
import 'package:schul_manager_2/core/updates/ota_manifest.dart';
import 'package:schul_manager_2/features/settings/ota_history.dart';
import 'package:schul_manager_2/features/settings/ota_text.dart';
import 'package:schul_manager_2/features/settings/ota_update_panel_native.dart';
import 'package:schul_manager_2/features/settings/ota_surface.dart';

import 'ota_manifest_test.dart' as fixture;
import 'ota_update_panel_test.dart' show FakeSession;
import 'ota_install_dialog_test.dart' show InstallController;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const fonts = String.fromEnvironment('SET_FONTS');
  if (fonts.isNotEmpty) {
    setUpAll(() async {
      for (final family in ['Roboto', 'MaterialIcons']) {
        final loader = FontLoader(family);
        for (final name
            in family == 'Roboto'
                ? ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']
                : ['materialicons-regular.otf']) {
          loader.addFont(
            Future.value(
              ByteData.sublistView(File('$fonts/$name').readAsBytesSync()),
            ),
          );
        }
        await loader.load();
      }
    });
  }
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  late OtaManifest offer, longOffer;
  setUpAll(() async {
    final key = await Ed25519().newKeyPairFromSeed(List.generate(32, (i) => i));
    final trust = OtaTrust(
      channel: OtaChannel.pilot,
      artifactOrigin: fixture.origin,
      webOrigin: fixture.webOrigin,
      keys: {'fixture': (await key.extractPublicKey()).bytes},
    );
    Future<OtaManifest> make(int count) async {
      final data = fixture.payload(build: 98, version: '1.1.2');
      data['notes']['de'] = List.filled(
        count,
        'Testversion · Die Update-Ansicht zeigt den Downloadfortschritt und die übertragene Datenmenge.',
      ).join('\n\n');
      return OtaManifest.verify(
        await fixture.sign(data, key),
        trust,
        fixture.now,
      );
    }

    offer = await make(1);
    longOffer = await make(30);
  });
  test(
    'display once on actual upgrade, isolated by channel and build',
    () async {
      final shown = <String?>[];
      Future<void> start(
        int build, {
        String channel = 'pilot',
        bool safe = true,
      }) => OtaHistory(channel).present(
        safe: () => safe,
        show: shown.add,
        language: 'de',
        build: build,
        version: '1.1.2',
      );
      await start(97);
      await OtaHistory('pilot').remember(offer);
      await start(97);
      await start(98, channel: 'owner');
      await start(98, safe: false);
      expect(shown, isEmpty);
      await Future.wait([start(98), start(98)]);
      await start(98);
      await start(97);
      await start(98);
      expect(shown, [offer.notes['de']]);
      await start(99);
      expect(shown.last, isNull);
    },
  );
  test('seven complete OTA translations', () {
    for (final key in OtaText.values) {
      expect(key.valuesByLanguage, hasLength(7));
      for (final l in ['de', 'en', 'lb', 'uk', 'ru', 'tr', 'pl']) {
        expect(key.inLanguage(l), isNotEmpty);
      }
    }
  });
  testWidgets('all languages retain close action with scaled long notes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 568),
              textScaler: TextScaler.linear(1.4),
            ),
            child: OtaWelcome(language, 'pilot', longOffer.notes['de']),
          ),
        ),
      );
      expect(
        find.text(OtaText.close.inLanguage(language)).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets(
    'wave respects live motion changes, endpoints and unknown totals',
    (tester) async {
      for (final (fraction, reduce, animated) in <(double?, bool, bool)>[
        (0, false, false),
        (.5, false, true),
        (.5, true, false),
        (null, true, false),
        (null, false, true),
        (1, false, false),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduce),
              child: Center(
                child: WavyProgressIndicator(
                  value: fraction,
                  semanticsLabel: 'Download',
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.hasRunningAnimations, animated);
        final node = tester.getSemantics(find.byType(WavyProgressIndicator));
        expect(
          node.value,
          fraction == null ? '' : '${(fraction * 100).floor()}',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets('actual wave, stop and track pixels across all themes', (
    tester,
  ) async {
    final model = InstallController(offer)
      ..received = 50
      ..total = 100;
    addTearDown(model.dispose);
    final settings = AppSettingsController();
    addTearDown(settings.dispose);
    final samples = <(String, ThemeData)>[];
    for (final brightness in Brightness.values) {
      for (int i = 0; i < AppSettingsController.accentColors.length; i++) {
        settings.accentIndex = i;
        samples.add((
          '${brightness.name} · ${i + 1}',
          SchulManagerApp.buildThemeForSettings(settings, brightness),
        ));
      }
    }
    expect(JStudiosV075ColorPair.presets, hasLength(17));
    for (int i = 0; i < 17; i++) {
      await settings.applyOledPreset(i);
      final theme = SchulManagerApp.buildThemeForSettings(
        settings,
        Brightness.dark,
        oled: true,
      );
      expect(
        theme.colorScheme.primary,
        JStudiosV075ColorPair.presets[i].accent,
      );
      samples.add((JStudiosV075ColorPair.presets[i].name, theme));
    }
    for (final accent in [
      const Color(0xfff569b0),
      const Color(0xff202020),
      Colors.black,
    ]) {
      await settings.setOledAccentColor(accent);
      final theme = SchulManagerApp.buildThemeForSettings(
        settings,
        Brightness.dark,
        oled: true,
      );
      expect(theme.colorScheme.primary, accent);
      samples.add((
        'Manual · #${accent.toARGB32().toRadixString(16).substring(2)}',
        theme,
      ));
    }
    final key = GlobalKey();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: RepaintBoundary(
            key: key,
            child: Wrap(
              children: [
                for (final (label, theme) in samples)
                  Theme(
                    data: theme,
                    child: Material(
                      color:
                          theme.dialogTheme.backgroundColor ??
                          theme.colorScheme.surfaceContainerHigh,
                      child: SizedBox(
                        width: 240,
                        height: 100,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                maxLines: 1,
                                style: theme.textTheme.labelLarge,
                              ),
                              const SizedBox(height: 8),
                              OtaProgress(model, 'de'),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final waves = find.byType(WavyProgressIndicator);
    expect(waves, findsNWidgets(samples.length));
    final bytes = await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      if (fonts.isNotEmpty) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory('build/unit05-shell').create(recursive: true);
        await File('build/unit05-shell/Flutter-12-accents.png')
            .writeAsBytes(png!.buffer.asUint8List());
      }
      final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return raw;
    });
    double contrast(Color a, Color b) {
      final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
      return x > y ? x / y : y / x;
    }

    for (int i = 0; i < samples.length; i++) {
      final (label, theme) = samples[i];
      final origin = tester.getTopLeft(waves.at(i));
      Color pixel(int x, int y) {
        final offset =
            ((origin.dy.round() + y) * 720 + origin.dx.round() + x) * 4;
        return Color.fromARGB(
          255,
          bytes!.getUint8(offset),
          bytes.getUint8(offset + 1),
          bytes.getUint8(offset + 2),
        );
      }

      final bg = pixel(145, 1),
          track = pixel(145, 8),
          dot = pixel(198, 8),
          line = pixel(8, 10);
      expect(dot, line, reason: label);
      if (i < 28) {
        expect(
          line.toARGB32(),
          theme.colorScheme.primary.toARGB32(),
          reason: label,
        );
      }
      final expected = Color.alphaBlend(line.withValues(alpha: .2), bg);
      for (final shift in [0, 8, 16]) {
        expect(
          (track.toARGB32() >> shift) & 255,
          closeTo((expected.toARGB32() >> shift) & 255, 2),
          reason: label,
        );
      }
      expect(contrast(line, bg), greaterThanOrEqualTo(3), reason: label);
      expect(contrast(line, track), greaterThanOrEqualTo(3), reason: label);
    }
  });
  testWidgets('unpinned excuses shortcut uses regular module navigation', (
    tester,
  ) async {
    final s = AppSettingsController()
      ..language = 'de'
      ..reduceMotion = true
      ..pinnedNavigation = ['overview', 'grades', 'calendar', 'settings'];
    addTearDown(s.dispose);
    await tester.pumpWidget(SchulManagerApp(settings: s));
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('v041-action-excuses'));
    await tester.scrollUntilVisible(
      action,
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('v041-dashboard-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<JStudiosV040Navigation>(find.byType(JStudiosV040Navigation))
          .selectedIndex,
      6,
    );
  });
  for (final (name, width, height, id, mode) in [
    ('01-phone', 390, 844, OtaPhase.available, AppThemeMode.light),
    ('02-download', 390, 844, OtaPhase.downloading, AppThemeMode.dark),
    ('09-wave-light', 390, 844, OtaPhase.downloading, AppThemeMode.light),
    ('10-wave-oled', 390, 844, OtaPhase.downloading, AppThemeMode.oled),
    ('11-wave-unknown', 390, 844, OtaPhase.downloading, AppThemeMode.dark),
    ('03-install', 390, 844, OtaPhase.staged, AppThemeMode.light),
    ('04-error', 390, 844, OtaPhase.failed, AppThemeMode.dark),
    ('05-welcome', 390, 844, OtaPhase.current, AppThemeMode.light),
    ('06-windows', 1440, 900, OtaPhase.available, AppThemeMode.dark),
    ('07-long', 320, 568, OtaPhase.available, AppThemeMode.light),
    ('08-oled', 390, 844, OtaPhase.available, AppThemeMode.oled),
  ]) {
    testWidgets('Unit05 shell $name', (tester) async {
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final s = AppSettingsController()
        ..language = 'de'
        ..themeMode = mode
        ..reduceMotion = !name.contains('wave');
      addTearDown(s.dispose);
      if (name == '09-wave-light') s.accentIndex = 3;
      if (name == '10-wave-oled') await s.applyOledPreset(13);
      if (name == '11-wave-unknown') s.accentIndex = 4;
      final key = GlobalKey();
      Future<void> capture(String label) async {
        if (fonts.isEmpty) return;
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory('build/unit05-shell').create(recursive: true);
          await File('build/unit05-shell/Flutter-$name-$label.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: SchulManagerApp(settings: s),
        ),
      );
      await tester.pumpAndSettle();

      if (name == '01-phone' || name == '06-windows') {
        expect(
          find.byKey(const ValueKey('v041-dashboard-scroll')),
          findsOneWidget,
        );
        await capture('dashboard');
        if (name == '01-phone') {
          tester.view.physicalSize = const Size(390, 1200);
          await tester.pumpAndSettle();
          await capture('dashboard-extended');
          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
        }
      }
      final controller = InstallController(
        name == '07-long' ? longOffer : offer,
      );
      final coordinator = OtaWorkspaceCoordinator(
        openSession: () async => FakeSession(controller),
        safeToNotify: () => true,
      );
      await coordinator.check();
      controller.phase = id;
      controller.received = 37 * 1048576;
      controller.total = name == '11-wave-unknown' ? 0 : 80 * 1048576;
      final context = tester.element(find.byType(JStudiosV040Navigation));
      final route = showDialog<void>(
        context: context,
        builder: (_) => id == OtaPhase.current
            ? OtaWelcome('de', 'pilot', offer.notes['de'])
            : OtaWorkspaceScope(
                notifier: coordinator,
                installUpdate: (_) async {},
                child: const OtaUpdatePanel(language: 'de', showHeading: false),
              ),
      );
      if (name.contains('wave')) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 2450));
        await tester.pump(const Duration(milliseconds: 200));
        final indicator = find.byType(WavyProgressIndicator);
        expect(indicator, findsOneWidget);
        final before = tester.widget<AlertDialog>(find.byType(AlertDialog));
        await capture('phase-a');
        await tester.pump(const Duration(milliseconds: 160));
        await capture('phase-b');
        expect(
          tester.widget<AlertDialog>(find.byType(AlertDialog)),
          same(before),
        );
        expect(tester.hasRunningAnimations, isTrue);
        expect(
          find.text('46 %'),
          name == '11-wave-unknown' ? findsNothing : findsOneWidget,
        );
        await tester.tap(find.text('Schließen'));
        await tester.pumpAndSettle();
        await route;
        await tester.pumpWidget(const SizedBox.shrink());
        await coordinator.close();
        return;
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (id == OtaPhase.available) {
        expect(
          find.byKey(const ValueKey('ota-download')).hitTestable(),
          findsOneWidget,
        );
      }
      await capture(id.name);
      if (id == OtaPhase.downloading) {
        expect(tester.hasRunningAnimations, isFalse);
        for (final size in [
          const Size(840, 720),
          const Size(390, 844),
          const Size(720, 300),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(find.text('46 %'), findsOneWidget);
          expect(
            tester.widget<AlertDialog>(find.byType(AlertDialog)).alignment,
            size.width < 600 ? Alignment.bottomCenter : Alignment.center,
          );
          expect(controller.checks, 1);
        }
        controller.total = 0;
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: OtaProgress(controller, 'de'))),
        );
        expect(
          tester
              .widget<WavyProgressIndicator>(find.byType(WavyProgressIndicator))
              .value,
          isNull,
        );
      } else {
        await tester.tap(find.text('Schließen'));
        await tester.pumpAndSettle();
        await route;
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await coordinator.close();
    });
  }
}
