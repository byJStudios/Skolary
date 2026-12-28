import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/core/app_version.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';
import 'package:schul_manager_2/core/updates/ota_panel_model.dart';
import 'package:schul_manager_2/features/settings/ota_update_panel_native.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_coordinator.dart';
import 'package:schul_manager_2/data/sync/private_web_receive_service.dart';
import 'package:schul_manager_2/shared/design/adaptive_glass.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/design_strings.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/updates/ota_workspace_coordinator.dart';
import 'package:schul_manager_2/features/settings/ota_workspace_host_native.dart';
import 'package:schul_manager_2/features/settings/settings_browser.dart';

Finder byId(String id) => find.byKey(ValueKey('settings-$id'));
Future<void> tap(WidgetTester tester, String id) async {
  await Scrollable.ensureVisible(tester.element(byId(id)), alignment: .5);
  await tester.pumpAndSettle();
  // A large row can extend behind the floating dock at 300% UI scale.
  // Tap only a point that actually hits the setting, never the overlay.
  final target = byId(id);
  if (target.hitTestable().evaluate().isEmpty) {
    final rect = tester.getRect(target);
    final point = [
      const Alignment(0, -.55),
      const Alignment(0, .55),
    ].firstWhere((a) => target.hitTestable(at: a).evaluate().isNotEmpty);
    await tester.tapAt(point.withinRect(rect));
  } else {
    await tester.tap(target);
  }
  await tester.pumpAndSettle();
}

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

  for (final (name, width, height, id, mode) in [
    ('01-windows-16-9', 1600, 900, 'theme', AppThemeMode.light),
    ('02-windows-16-10', 1440, 900, 'modules', AppThemeMode.dark),
    ('03-window', 700, 740, 'appearance', AppThemeMode.light),
    ('04-tablet', 1194, 834, 'glass', AppThemeMode.dark),
    ('05-book', 1120, 840, 'appearance', AppThemeMode.light),
    ('06-phone', 390, 844, 'theme', AppThemeMode.light),
    ('07-phone', 390, 844, 'glass', AppThemeMode.oled),
    ('09-phone-dark', 390, 844, 'theme', AppThemeMode.dark),
    ('10-phone-oled', 390, 844, 'theme', AppThemeMode.oled),
    ('08-phone', 390, 844, 'modules', AppThemeMode.light),
  ]) {
    testWidgets('Unit04 shell $name', (tester) async {
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      if (name == '05-book') {
        tester.view.displayFeatures = const [
          ui.DisplayFeature(
            bounds: Rect.fromLTWH(560, 0, 0, 840),
            type: ui.DisplayFeatureType.fold,
            state: ui.DisplayFeatureState.postureHalfOpened,
          ),
        ];
        addTearDown(tester.view.resetDisplayFeatures);
      }
      final s = AppSettingsController()
        ..language = 'de'
        ..themeMode = mode
        ..reduceMotion = true;
      addTearDown(s.dispose);
      final key = GlobalKey();
      Future<void> capture(String label) async {
        if (fonts.isEmpty) return;
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory('build/unit04-shell').create(recursive: true);
          await File('build/unit04-shell/Flutter-$name-$label.png')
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
      tester
          .widget<JStudiosV040Navigation>(find.byType(JStudiosV040Navigation))
          .onSelect(5);
      await tester.pumpAndSettle();
      await tap(tester, 'appearance');
      if (id != 'appearance') await tap(tester, id);
      if (name == '08-phone') {
        await tester.tap(find.byKey(const ValueKey('module-sort')));
        await tester.pumpAndSettle();
        expect(find.byType(ReorderableDragStartListener), findsWidgets);
      }
      if (name == '05-book') {
        expect(
          find.byKey(const ValueKey('v048-settings-information')),
          findsOneWidget,
        );
      }
      await capture(id);
      if (name == '10-phone-oled') {
        for (int i = 0; i < 17; i++) {
          expect(find.byKey(ValueKey('v075-preset-$i')), findsOneWidget);
        }
        Future<void> reveal(Finder target, double alignment) async {
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: alignment,
          );
          await tester.pumpAndSettle();
        }

        await reveal(find.byKey(const ValueKey('v075-preset-0')), .16);
        await capture('gallery');
        await reveal(find.byKey(const ValueKey('v075-preset-8')), .16);
        await capture('gallery-2');
        final last = find.byKey(const ValueKey('v075-preset-16'));
        await reveal(last, .42);
        await tester.tap(last);
        await tester.pumpAndSettle();
        expect(s.oledPresetIndex, 16);
        expect(
          tester
              .widget<SettingsBrowser>(find.byType(SettingsBrowser))
              .entries
              .singleWhere((e) => e.id == 'appearance')
              .summary,
          contains('Lunar'),
        );
        await reveal(find.text('Standardfarben'), .54);
        await capture('manual');
        for (final entry in [('Glas #', '25374A'), ('Akzent #', 'B0D5FF')]) {
          final button = find.textContaining(entry.$1);
          await reveal(button, .5);
          await tester.tap(button);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            ),
            entry.$2,
          );
          await tester.pumpAndSettle();
          await capture(entry.$1 == 'Glas #' ? 'picker' : 'accent');
          await tester.tap(find.text(DesignStrings('de')(DesignMessage.apply)));
          await tester.pumpAndSettle();
        }
        expect(s.oledGlassColor, const Color(0xff25374a));
        expect(s.oledAccentColor, const Color(0xffb0d5ff));
        expect(
          tester
              .widget<SettingsBrowser>(find.byType(SettingsBrowser))
              .entries
              .singleWhere((e) => e.id == 'appearance')
              .summary,
          contains('#25374A / #B0D5FF'),
        );
        final restored = AppSettingsController();
        addTearDown(restored.dispose);
        await restored.load();
        expect(restored.oledGlassColor, s.oledGlassColor);
        expect(restored.oledAccentColor, s.oledAccentColor);
        await tester.tap(find.text('Standardfarben'));
        await tester.pumpAndSettle();
        expect(s.oledPresetIndex, 0);
      }
      if (name == '06-phone' || name == '09-phone-dark') {
        final count = AppSettingsController.accentColors.length;
        final last = find.byTooltip('Akzentfarbe $count');
        await Scrollable.ensureVisible(tester.element(last), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(last);
        await tester.pumpAndSettle();
        expect(s.accentIndex, count - 1);
      }
      if (name == '06-phone') {
        final restored = AppSettingsController();
        addTearDown(restored.dispose);
        await restored.load();
        expect(restored.accentIndex, s.accentIndex);
        await tester.tap(find.byKey(const ValueKey('theme-system')));
        await tester.pumpAndSettle();
        expect(s.themeMode, AppThemeMode.system);
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        for (final brightness in [Brightness.dark, Brightness.light]) {
          tester.binding.platformDispatcher.platformBrightnessTestValue =
              brightness;
          await tester.pumpAndSettle();
          expect(
            Theme.of(tester.element(find.byType(ThemeSample).first)).brightness,
            brightness,
          );
          expect(find.byTooltip('Akzentfarbe 1'), findsOneWidget);
        }
      }
      if (name == '01-windows-16-9') {
        expect(byId('split'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('theme-dark')));
        await tester.pumpAndSettle();
        expect(s.themeMode, AppThemeMode.dark);
        tester.view.physicalSize = const Size(420, 840);
        await tester.pumpAndSettle();
        expect(byId('split'), findsNothing);
        expect(find.byType(ThemeSample), findsNWidgets(4));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  test('signature and OTA summaries cover all locales and phases', () {
    for (final language in AppStrings.languageNames.keys) {
      expect(signatureSummary(7, language), contains('7/15'));
      expect(signatureSummary(15, language), isNot(contains('15/15')));
      expect(
        OtaPhase.values
            .map((phase) => OtaUpdatePanel.updateSummary(phase, language))
            .toSet(),
        hasLength(OtaPhase.values.length),
      );
    }
    expect(signatureSummary(15, 'de'), 'Alle Unterschriften registriert');
  });

  testWidgets('live overview follows local settings and existing services', (
    tester,
  ) async {
    final settings = AppSettingsController()..language = 'de';
    addTearDown(settings.dispose);
    int checks = 0, receives = 0;
    final ota = OtaWorkspaceCoordinator(
      openSession: () async {
        checks++;
        throw StateError('offline');
      },
      safeToNotify: () => false,
    );
    addTearDown(ota.close);
    final receive = PrivateWebReceiveCoordinator(
      canImport: () => true,
      run:
          ({
            required interactive,
            required sessionActive,
            required mayImport,
          }) async {
            receives++;
            return const PrivateWebReceiveResult(
              PrivateWebReceiveStatus.current,
            );
          },
    );
    addTearDown(receive.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OtaWorkspaceScope(
            notifier: ota,
            child: SettingsPanel(
              settings: settings,
              texts: const AppStrings('de'),
              privateWebReceive: receive,
              user: const MicrosoftUser(
                id: 'sample',
                tenantId: 'test',
                email: 'sample@example.invalid',
                displayName: 'Alex',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String summary(String id) => tester
        .widget<SettingsBrowser>(find.byType(SettingsBrowser))
        .entries
        .singleWhere((e) => e.id == id)
        .summary;
    expect(summary('profile'), 'Alex');
    expect(summary('about'), JStudiosAppVersion.release);
    expect(summary('updates'), 'Noch nicht geprüft');
    expect(summary('appearance'), contains('Midnight Sapphire'));
    final off = summary('sync');
    await settings.setTheme(AppThemeMode.dark);
    await settings.setAccent(1);
    await settings.setSemester(AppSettingsController.semesters.last);
    await tester.pumpAndSettle();
    expect(summary('school'), contains(settings.defaultSemester));
    expect(summary('appearance'), 'Dunkel · Violett');
    expect(checks, 0);
    expect(receives, 0);
    await receive.enable();
    await ota.check();
    await tester.pumpAndSettle();
    expect(summary('updates'), contains('fehlgeschlagen'));
    expect(summary('sync'), isNot(off));
    receive.disable();
    await tester.pumpAndSettle();
    expect(summary('sync'), off);
    final editor = tester
        .widget<SettingsBrowser>(find.byType(SettingsBrowser))
        .entries
        .singleWhere((e) => e.id == 'excuses')
        .controls
        .whereType<JStudiosSignatureSettings>()
        .single;
    editor.onCount!(9);
    await tester.pump();
    expect(summary('excuses'), contains('9/15'));
    editor.onCount!(15);
    await tester.pump();
    expect(summary('excuses'), 'Alle Unterschriften registriert');
    expect(checks, 1);
    expect(receives, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('manual semester survives restart and repeated selection', () async {
    for (final term in AppSettingsController.semesters) {
      final settings = AppSettingsController(storageScope: 'term-test');
      await settings.load();
      await settings.setSemester(term);
      settings.dispose();
      final restored = AppSettingsController(storageScope: 'term-test');
      await restored.load();
      expect(restored.defaultSemester, term);
      restored.dispose();
    }
  });

  testWidgets('restore layout from 300 percent inside settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppSettingsController()..language = 'de';
    addTearDown(s.dispose);
    await tester.pumpWidget(SchulManagerApp(settings: s));
    await tester.pumpAndSettle();
    JStudiosV040Navigation nav() => tester.widget<JStudiosV040Navigation>(
      find.byType(JStudiosV040Navigation),
    );
    nav().onSelect(5);
    await tester.pumpAndSettle();
    await tap(tester, 'appearance');
    await tap(tester, 'layout');
    for (final scale in [3.0, 1.0, 2.0, 1.0]) {
      await s.setUiScale(scale);
      await tester.pumpAndSettle();
      await s.setTextScale(scale == 3 ? 1.5 : 1);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(nav().selectedIndex, 5);
      expect(find.byType(AppBar), findsWidgets);
      expect(
        find.byType(JStudiosV071NavigationCanvas),
        scale == 1 ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey('jstudios-bottom-pill')),
        scale == 1 ? findsNothing : findsOneWidget,
      );
      expect(find.byType(ChoiceChip), findsWidgets);
    }
    nav().onSelect(0);
    await tester.pumpAndSettle();
    expect(nav().selectedIndex, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('all UI scales and text scaling preserve settings navigation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final s = AppSettingsController()
      ..language = 'de'
      ..reduceMotion = true;
    addTearDown(s.dispose);
    await tester.pumpWidget(SchulManagerApp(settings: s));
    await tester.pumpAndSettle();
    tester
        .widget<JStudiosV040Navigation>(find.byType(JStudiosV040Navigation))
        .onSelect(5);
    await tester.pumpAndSettle();
    for (final scale in AppSettingsController.uiScales) {
      await s.setUiScale(scale);
      await s.setTextScale(scale == 3 ? 1.5 : 1);
      await tester.pumpAndSettle();
      expect(byId('profile'), findsOneWidget);
      await tap(tester, 'appearance');
      await tap(tester, 'layout');
      expect(find.byType(ChoiceChip), findsWidgets);
      await tap(tester, 'back');
      await tap(tester, 'back');
      expect(tester.takeException(), isNull, reason: 'scale $scale');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'anonymous sections are reachable and unavailable tools stay hidden',
    (tester) async {
      final settings = AppSettingsController()..language = 'de';
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPanel(
              settings: settings,
              texts: const AppStrings('de'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final id in [
        'profile',
        'excuses',
        'dashboard',
        'school',
        'sync',
        'privacy',
        'about',
      ]) {
        await tap(tester, id);
        expect(byId('back'), findsOneWidget);
        expect(find.byType(SettingsBrowser), findsOneWidget);
        await tap(tester, 'back');
      }
      for (final term in [
        'Analytics',
        'Updates',
        'Schuldaten teilen',
        'ZIP',
        'Browser-Speicher',
      ]) {
        await tester.enterText(byId('search'), term);
        await tester.pumpAndSettle();
        expect(
          find.text('Keine passenden Einstellungen'),
          findsOneWidget,
          reason: term,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('localized search maps every signature alias to registration', (
    tester,
  ) async {
    final s = AppSettingsController();
    addTearDown(s.dispose);
    for (final pair in const {
      'de': 'Signatur',
      'en': 'signature',
      'tr': 'imza',
      'pl': 'podpis',
      'lb': 'Ënnerschrëft',
      'uk': 'Підпис',
      'ru': 'Подпись',
    }.entries) {
      s.language = pair.key;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPanel(settings: s, texts: AppStrings(pair.key)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        byId('search'),
        SettingsCopy.forLanguage(pair.key).colors,
      );
      await tester.pumpAndSettle();
      expect(byId('theme'), findsOneWidget);
      expect(byId('colors'), findsNothing);
      await tester.enterText(byId('search'), pair.value);
      await tester.pumpAndSettle();
      expect(byId('excuses'), findsOneWidget, reason: pair.key);
      await tester.enterText(
        byId('search'),
        DesignStrings(pair.key)(DesignMessage.sortPins),
      );
      await tester.pumpAndSettle();
      expect(byId('modules'), findsOneWidget, reason: pair.key);
      await tap(tester, 'modules');
      expect(find.byKey(const ValueKey('module-sort')), findsOneWidget);
      await tap(tester, 'back');
      await tester.enterText(byId('search'), '');
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'a saved preference can change through search and survives reopening',
    (tester) async {
      final settings = AppSettingsController(storageScope: 'set-write');
      addTearDown(settings.dispose);
      await settings.load();
      await settings.setLanguage('de');
      final before = settings.boldText;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: settings,
              builder: (_, _) => SettingsPanel(
                settings: settings,
                texts: const AppStrings('de'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bold = const AppStrings('de')('boldText');
      await tester.enterText(byId('search'), bold);
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(
          find.descendant(
            of: find.byType(SwitchListTile),
            matching: find.text(bold),
          ),
        ),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(SwitchListTile),
          matching: find.text(bold),
        ),
      );
      await tester.pumpAndSettle();
      expect(settings.boldText, !before);
      await tap(tester, 'back');
      final reopened = AppSettingsController(storageScope: 'set-write');
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.boldText, !before);
      expect(reopened.language, 'de');
    },
  );
  testWidgets('Universal Back unwinds settings before module history', (
    tester,
  ) async {
    final settings = AppSettingsController()
      ..language = 'de'
      ..reduceMotion = true;
    addTearDown(settings.dispose);
    await tester.pumpWidget(SchulManagerApp(settings: settings));
    await tester.pumpAndSettle();
    JStudiosV040Navigation nav() =>
        tester.widget(find.byType(JStudiosV040Navigation));
    nav().onSelect(5);
    await tester.pumpAndSettle();
    await tap(tester, 'appearance');
    await tap(tester, 'glass');
    await tester.dragFrom(const Offset(360, 300), const Offset(230, 0));
    await tester.pumpAndSettle();
    expect(nav().selectedIndex, 5);
    for (final id in ['glass', 'appearance']) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(nav().selectedIndex, 5);
      expect(byId(id), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(nav().selectedIndex, 0);
  });

  testWidgets(
    'search honors availability and restores query, scroll and preferences',
    (tester) async {
      final s = AppSettingsController(storageScope: 'set-test');
      addTearDown(s.dispose);
      await s.load();
      await s.setLanguage('de');
      await s.applyOledPreset(3);
      await s.setGlassBlur(22);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPanel(settings: s, texts: const AppStrings('de')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final id in ['updates', 'share']) {
        expect(byId(id), findsNothing);
      }
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      // Preserve the measured offset. The generic tap helper recenters
      // its target and can change that offset before navigation starts.
      final offset = scroll.pixels;
      expect(byId('about').hitTestable(), findsOneWidget);
      await tester.tap(byId('about'));
      await tester.pumpAndSettle();
      await tester.tap(byId('back'));
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        offset,
      );
      await tester.ensureVisible(byId('search'));
      for (final pair in {
        'Unterschrift': 'excuses',
        'Deckkraft': 'glass',
        'Unschärfe': 'glass',
        'OLED': 'theme',
        'Semester': 'school',
        'OneDrive': 'sync',
        'Sprache': 'layout',
        'Navigation': 'modules',
      }.entries) {
        await tester.enterText(byId('search'), pair.key);
        await tester.pumpAndSettle();
        expect(byId(pair.value), findsOneWidget, reason: pair.key);
      }
      await tester.enterText(byId('search'), 'Deckkraft');
      await tester.pumpAndSettle();
      await tap(tester, 'glass');
      expect(find.byKey(const ValueKey('v044-glass-opacity')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(byId('search')).controller!.text,
        'Deckkraft',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(byId('search')).controller!.text,
        isEmpty,
      );
      expect(byId('profile'), findsOneWidget);
      final reopened = AppSettingsController(storageScope: 'set-test');
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.glassBlur, 22);
      expect(reopened.oledPresetIndex, 3);
      expect(reopened.language, 'de');
    },
  );

  for (final (width, height, mode, language) in [
    (390, 844, AppThemeMode.oled, 'de'),
    (820, 920, AppThemeMode.light, 'en'),
    (1120, 760, AppThemeMode.dark, 'de'),
    (320, 590, AppThemeMode.light, 'pl'),
    (450, 360, AppThemeMode.oled, 'ru'),
    (420, 820, AppThemeMode.dark, 'lb'),
    (1024, 768, AppThemeMode.light, 'tr'),
    (1366, 768, AppThemeMode.oled, 'uk'),
    (1920, 1080, AppThemeMode.light, 'de'),
    (2560, 1440, AppThemeMode.dark, 'de'),
  ]) {
    testWidgets('settings pages $width $mode', (tester) async {
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final s = AppSettingsController()
        ..language = language
        ..themeMode = mode;
      addTearDown(s.dispose);
      final key = GlobalKey();
      final ota = OtaWorkspaceCoordinator(
        openSession: () => throw StateError('offline'),
        safeToNotify: () => false,
      );
      addTearDown(ota.close);
      Future<void> capture(String label) async {
        if (fonts.isEmpty) return;
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory('build/settings-evidence').create(recursive: true);
          await File('build/settings-evidence/$width-$label.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      final folds = ValueNotifier<List<ui.DisplayFeature>>(const []);
      addTearDown(folds.dispose);
      final theme = ThemeData(
        useMaterial3: true,
        fontFamily: 'Roboto',
        brightness: mode == AppThemeMode.light
            ? Brightness.light
            : Brightness.dark,
        scaffoldBackgroundColor: mode == AppThemeMode.oled
            ? Colors.black
            : null,
        colorSchemeSeed: s.accentColor,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) =>
              ValueListenableBuilder<List<ui.DisplayFeature>>(
                valueListenable: folds,
                builder: (context, value, _) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(displayFeatures: value),
                  child: child!,
                ),
              ),
          home: RepaintBoundary(
            key: key,
            child: Scaffold(
              body: OtaWorkspaceScope(
                notifier: ota,
                child: Padding(
                  padding: EdgeInsets.zero,
                  child: ListenableBuilder(
                    listenable: s,
                    builder: (_, _) => SettingsPanel(
                      settings: s,
                      texts: AppStrings(language),
                      user: const MicrosoftUser(
                        id: 'sample',
                        tenantId: 'test',
                        email: 'sample@example.invalid',
                        displayName: 'Alex',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final catalog = tester
          .widget<SettingsBrowser>(find.byType(SettingsBrowser))
          .entries;
      expect(catalog.map((e) => e.id), [
        'updates',
        'profile',
        'excuses',
        'appearance',
        'theme',
        'glass',
        'modules',
        'layout',
        'dashboard',
        'school',
        'share',
        'sync',
        'privacy',
        'about',
      ]);
      await capture('index');
      for (final id in [
        'profile',
        'excuses',
        'school',
        'share',
        'privacy',
        'about',
        'dashboard',
        'updates',
      ]) {
        await tap(tester, id);
        expect(byId('back'), findsOneWidget, reason: id);
        if (id == 'excuses') {
          expect(byId('register-signature'), findsOneWidget);
          await capture('signature');
        }
        await tap(tester, 'back');
      }
      await tap(tester, 'appearance');
      await capture('appearance');
      if (width == 1120) {
        for (final book in [true, false]) {
          folds.value = [
            ui.DisplayFeature(
              bounds: book
                  ? const Rect.fromLTWH(560, 0, 0, 760)
                  : const Rect.fromLTWH(0, 380, 1120, 0),
              type: ui.DisplayFeatureType.fold,
              state: ui.DisplayFeatureState.postureHalfOpened,
            ),
          ];
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('v048-settings-information')),
            findsOneWidget,
          );
          expect(byId('glass'), findsOneWidget);
          await capture(book ? 'book' : 'tabletop');
        }
        folds.value = [];
        await tester.pumpAndSettle();
      }
      for (final id in ['theme', 'glass', 'modules', 'layout']) {
        await tap(tester, id);
        expect(tester.takeException(), isNull);
        if (id == 'glass' || id == 'theme') await capture(id);
        if (id == 'modules' && width == 390) {
          final header = find.descendant(
            of: find.byType(SliverAppBar),
            matching: find.byType(JStudiosV065GlassSurface),
          );
          final initial = tester.getSize(header).height;
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, -180),
          );
          await tester.pumpAndSettle();
          expect(tester.getSize(header).height, lessThan(initial));
          expect(byId('back').hitTestable(), findsOneWidget);
          await capture('collapsed');
        }
        if (id == 'glass') {
          Color? swatch() => tester.widget<Icon>(byId('swatch')).color;
          final color = swatch();
          await s.setGlassBlur(22);
          await s.setGlassOpacity(.72);
          await s.setGlassEnabled(false);
          await tester.pumpAndSettle();
          expect(swatch(), color);
          await s.applyOledPreset(4);
          await tester.pumpAndSettle();
          expect(swatch(), isNot(color));
          await capture('tint');
        }
        await tap(tester, 'back');
      }
      await tap(tester, 'back');
      await tester.enterText(
        byId('search'),
        language == 'de' ? 'Unterschrift' : 'PDF',
      );
      await tester.pumpAndSettle();
      expect(byId('excuses'), findsOneWidget);
      await capture('search');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
