import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/oobe_preferences.dart';
import 'package:schul_manager_2/core/oobe_strings.dart';
import 'package:schul_manager_2/core/storage/oobe_local_evidence_native.dart'
    as native;
import 'package:schul_manager_2/features/onboarding/oobe_guide.dart';
import 'package:schul_manager_2/shared/design/color_pairs.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  const profile = 'jstudios.profile.fixture.1.';
  AppSettingsController controller([String scope = 'fixture']) =>
      AppSettingsController(storageScope: scope);
  Future<bool> fresh(AppSettingsController c, {bool filesAbsent = true}) =>
      c.canOfferInitialOobe(
        profilePrefix: profile,
        noExistingFiles: () async => filesAbsent,
      );
  Future<bool> complete(
    AppSettingsController c,
    OobeChoice choice, {
    bool active = true,
    bool filesAbsent = true,
  }) => c.completeInitialOobe(
    choice,
    profilePrefix: profile,
    noExistingFiles: () async => filesAbsent,
    sessionActive: () => active,
  );
  test('signature portal language loading never writes normal workspace preferences', () async {
    final c = controller();
    addTearDown(c.dispose);
    final prefs = SharedPreferencesAsync();
    const prefix = 'schoolmanager.v02.fixture.';
    await prefs.setString('${prefix}excuseShareText', 'preserve');
    await c.loadSignaturePortalLanguage('en');
    expect(c.language, 'en');
    expect(await prefs.getString('${prefix}language'), isNull);
    expect(await prefs.getString('${prefix}excuseShareText'), 'preserve');
    await prefs.setString('${prefix}language', 'system');
    await c.loadSignaturePortalLanguage('en');
    expect(c.language, 'system');
    await prefs.setString('${prefix}language', 'de');
    await c.loadSignaturePortalLanguage('en');
    expect(c.language, 'de');
  });

  test('versioned choice only accepts complete valid schema', () {
    expect(
      OobeChoice.decode(const OobeChoice(preset: 16).encode())?.preset,
      16,
    );
    expect(OobeChoice.decode(const OobeChoice().encode())?.preset, isNull);
    for (final raw in [
      null,
      '',
      '{}',
      '{"version":2,"completed":true,"preset":1}',
      '{"version":1,"completed":false,"preset":1}',
      '{"version":1,"completed":true,"preset":17}',
      '{"version":1,"completed":true}',
    ]) {
      expect(OobeChoice.decode(raw), isNull);
    }
    expect(() => const OobeChoice(preset: 17).encode(), throwsArgumentError);
  });
  test('fresh local profile can complete; selection persists and other scope stays independent', () async {
    final c = controller();
    addTearDown(c.dispose);
    expect(await fresh(c), isTrue);
    expect(await complete(c, const OobeChoice(preset: 16)), isTrue);
    expect(await fresh(c), isFalse);
    await c.load();
    expect(c.oledPresetIndex, 16);
    expect(c.oledGlassColor, JStudiosV075ColorPair.presets[16].glass);
    final reopened = controller();
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.oledPresetIndex, 16);
    final other = controller('other');
    addTearDown(other.dispose);
    expect(await fresh(other), isTrue);
    await other.load();
    expect(other.oledPresetIndex, 0);
  });
  test(
    'explicit skip persists completion without changing default design',
    () async {
      final c = controller();
      addTearDown(c.dispose);
      expect(await complete(c, const OobeChoice()), isTrue);
      expect(await fresh(c), isFalse);
      await c.load();
      expect(c.oledPresetIndex, 0);
      expect(c.compactMode, isTrue);
      expect(c.glassOpacity, 0.35);
    },
  );
  test(
    'existing account settings or profile cannot trigger automatic setup',
    () async {
      final c = controller();
      addTearDown(c.dispose);
      await c.applyOledPreset(4);
      expect(await fresh(c), isFalse);
      expect(await complete(c, const OobeChoice(preset: 16)), isFalse);
      await c.load();
      expect(c.oledPresetIndex, 4);
      final other = controller('other');
      addTearDown(other.dispose);
      await SharedPreferencesAsync().setString(
        '${profile}name',
        'Existing fixture',
      );
      expect(await fresh(other), isFalse);
    },
  );
  test(
    'unknown files, errors and revoked session do not create marker',
    () async {
      final c = controller();
      addTearDown(c.dispose);
      expect(await fresh(c, filesAbsent: false), isFalse);
      expect(
        await c.canOfferInitialOobe(
          profilePrefix: profile,
          noExistingFiles: () async => throw StateError('unavailable'),
        ),
        isFalse,
      );
      expect(
        await complete(c, const OobeChoice(preset: 16), active: false),
        isFalse,
      );
      expect(
        await complete(c, const OobeChoice(preset: 16), filesAbsent: false),
        isFalse,
      );
      expect(await fresh(c), isTrue);
    },
  );
  test(
    'corrupt marker is not fresh and does not change ordinary design',
    () async {
      final c = controller();
      addTearDown(c.dispose);
      await SharedPreferencesAsync().setInt(
        'schoolmanager.v02.fixture.oobeV1',
        123,
      );
      expect(await fresh(c), isFalse);
      await c.load();
      expect(c.oledPresetIndex, 0);
    },
  );
  test(
    'later explicit preset and single custom color win across restart',
    () async {
      final c = controller();
      addTearDown(c.dispose);
      expect(await complete(c, const OobeChoice(preset: 16)), isTrue);
      await c.load();
      const custom = Color(0xFF123456);
      await c.setOledGlassColor(custom);
      final reopened = controller();
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.oledGlassColor, custom);
      expect(
        reopened.oledAccentColor,
        JStudiosV075ColorPair.presets[16].accent,
      );
      expect(reopened.oledPresetIndex, -1);
      await reopened.applyOledPreset(4);
      final next = controller();
      addTearDown(next.dispose);
      await next.load();
      expect(next.oledPresetIndex, 4);
    },
  );
  test(
    'native file evidence blocks existing DB sidecars, revision and profile',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'oobe-evidence-fixture-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final scope = 'a' * 64, photo = '${'b' * 64}.jpg';
      final school = 'school_$scope.sqlite';
      Future<bool> probe() => native.hasNoExistingOobeFiles(
        schoolFileName: school,
        profileFileName: photo,
        fixtureRoot: dir.path,
      );
      expect(await probe(), isTrue);
      final folder = await Directory('${dir.path}/jstudios_school_records')
          .create();
      for (final name in [
        school,
        '$school-wal',
        'skolary_revision_v1_$scope.sqlite',
      ]) {
        final file = await File('${folder.path}/$name')
            .writeAsString('fixture');
        expect(await probe(), isFalse);
        await file.delete();
      }
      final photos = await Directory('${dir.path}/JStudios/ProfilePhotos')
          .create(recursive: true);
      final pic = await File('${photos.path}/$photo').writeAsString('fixture');
      expect(await probe(), isFalse);
      await pic.delete();
      expect(await probe(), isTrue);
    },
  );
  for (final lang in AppSettingsController.languages) {
    testWidgets(
      'initial setup returns explicit design only on finish in $lang',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        OobeChoice? choice;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  child: const Text('open'),
                  onPressed: () async {
                    choice = await OobeGuide.openSetup(
                      context,
                      language: lang,
                      reduceMotion: true,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        final next = find.byKey(const ValueKey('oobe-next'));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final t = OobeStrings(lang);
        expect(find.text(t.step(3, 5)), findsOneWidget);
        expect(find.text(t(OobeMessage.makeItYours)), findsOneWidget);
        expect(find.byKey(const ValueKey('oobe-back')), findsNothing);
        final apply = find.byKey(const ValueKey('oobe-apply-design'));
        expect(apply, findsNothing);
        final design = find.byKey(const ValueKey('oobe-preset-16'));
        await tester.ensureVisible(design);
        await tester.tap(design);
        await tester.pumpAndSettle();
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(choice, isNull);
        expect(find.text(t.step(4, 5)), findsOneWidget);
        expect(find.text(t(OobeMessage.discover)), findsOneWidget);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(choice, isNull);
        expect(find.text(t.step(5, 5)), findsOneWidget);
        expect(find.text(t(OobeMessage.ready)), findsOneWidget);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(choice?.preset, 16);
        choice = null;
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(design);
        await tester.tap(design);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('oobe-close')));
        await tester.pumpAndSettle();
        expect(choice, isNotNull);
        expect(choice?.preset, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
