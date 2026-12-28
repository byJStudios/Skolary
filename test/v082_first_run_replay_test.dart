import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/legal_release_bundle.dart';
import 'package:schul_manager_2/core/oobe_strings.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/skolary_assets.dart';
import 'package:schul_manager_2/features/onboarding/first_run_replay.dart';

import 'v082_legal_acceptance_test.dart' show bundle;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test('real bundled document bytes match committed pin', () async {
    final pin = File('scripts/skolary-legal-bundle.sha256')
        .readAsStringSync()
        .trim();
    final bytes = await loadSkolaryAsset(LegalReleaseBundle.asset);
    final docs = LegalReleaseBundle.parse(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      pin,
    );
    expect(docs.terms.version, '2026-12-08-stable-terms');
    expect(docs.privacy.version, '2026-12-28-v111-privacy-2');
    expect(docs.privacy.text, contains('Optionale Nutzungsstatistik'));
    expect(docs.privacy.text, contains('90 Tagen'));
    expect(docs.privacy.text, contains('Zentrale Pilotfreigabe'));
    expect(docs.terms.text, contains('Skolary'));
    expect(docs.privacy.text, contains('UTC'));
    expect(docs.terms.text, isNot(contains('nicht freigegeben)')));
    if (LegalReleaseBundle.enabled && LegalReleaseBundle.pinnedSha256 == pin) {
      expect((await LegalReleaseBundle.load()).fingerprint, docs.fingerprint);
    }
  });
  testWidgets('six-phase replay never writes profile, language or consent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = SharedPreferencesAsync();
    final settings = AppSettingsController(storageScope: 'replay-test');
    addTearDown(settings.dispose);
    await settings.setPinnedNavigation(['calendar', 'grades']);
    await settings.setNavigationEnabled('report', false);
    await prefs.setString('skolary.login.language.v1', 'de');
    final before = await prefs.getAll();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FirstRunReplay(
                    language: 'de',
                    reduceMotion: true,
                    bundle: bundle(),
                  ),
                ),
              ),
              child: const Text('Replay'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> key(String value) => tap(find.byKey(ValueKey(value)));
    await tap(find.text('Replay'));
    await key('first-language-en');
    await key('first-language-continue');
    expect(find.text(OobeStrings('en').step(2, 6)), findsOneWidget);
    await key('oobe-preset-16');
    expect(find.byKey(const ValueKey('oobe-apply-design')), findsNothing);
    await key('oobe-next');
    expect(find.text(OobeStrings('en').step(3, 6)), findsOneWidget);
    await key('oobe-replay-connect');
    expect(find.text(OobeStrings('en').step(4, 6)), findsOneWidget);
    await key('legal-open-terms');
    await key('legal-terms');
    await key('legal-document-confirm');
    await key('legal-open-privacy');
    await key('legal-privacy');
    await key('legal-document-confirm');
    await key('legal-accept');
    expect(find.text(OobeStrings('en').step(5, 6)), findsOneWidget);
    await key('oobe-next');
    expect(find.text(OobeStrings('en').step(6, 6)), findsOneWidget);
    await key('oobe-next');
    expect(find.text('Replay'), findsOneWidget);
    expect(await prefs.getAll(), before);
    expect(tester.takeException(), isNull);
  });
}
