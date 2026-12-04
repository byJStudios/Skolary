import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/login_strings.dart';
import 'package:schul_manager_2/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test('every login message exists in all seven languages', () {
    for (final language in AppSettingsController.languages) {
      final strings = LoginStrings(language);
      for (final key in LoginMessage.values) {
        expect(strings(key).trim(), isNotEmpty);
        expect(strings(key), isNot(contains('\uFFFD')));
      }
    }
    expect(
      const LoginStrings('de')(LoginMessage.restore),
      contains('\u00fcberpr\u00fcft'),
    );
    expect(
      const LoginStrings('ru')(LoginMessage.language),
      '\u042f\u0437\u044b\u043a',
    );
    expect(const LoginStrings('pl')(LoginMessage.language), 'J\u0119zyk');
    expect(
      const LoginStrings('uk')(LoginMessage.language),
      '\u041c\u043e\u0432\u0430',
    );
  });
  test(
    'language is persisted before login and adopted only for unset profile',
    () async {
      final p = LoginLanguagePreference();
      expect(await p.load(), 'system');
      await p.save('tr');
      expect(await LoginLanguagePreference().load(), 'tr');
      expect(LoginLanguagePreference.resolve('system', 'uk'), 'uk');
      expect(LoginLanguagePreference.resolve('system', 'unsupported'), 'de');
      final first = AppSettingsController(storageScope: 'first');
      final existing = AppSettingsController(storageScope: 'existing');
      await first.load();
      await existing.load();
      await existing.setLanguage('lb');
      await first.adoptInitialLanguage(await p.load());
      await existing.adoptInitialLanguage(await p.load());
      expect(first.language, 'tr');
      expect(existing.language, 'lb');
      await first.setLanguage('system');
      await first.adoptInitialLanguage('ru');
      expect(first.language, 'system');
      first.dispose();
      existing.dispose();
    },
  );
  testWidgets('login selector renders every language at 375 logical pixels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // No interactive sign-in, no real accounts, no seeded credentials.
    // This covers returning login, not the separate fresh-install OOBE.
    await LoginLanguagePreference().confirmInitial('de');
    await tester.pumpWidget(const JStudiosAccessGate());
    await tester.pumpAndSettle();
    final finder = find.byKey(const ValueKey('skolary-login-language'));
    expect(finder, findsOneWidget);
    for (final language in AppSettingsController.languages) {
      final selector = tester.widget<DropdownButton<String>>(finder);
      selector.onChanged?.call(language);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<DropdownButton<String>>(finder).value, language);
      expect(
        find.text(const LoginStrings('de')(LoginMessage.language)),
        language == 'de' ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
