import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/login_strings.dart';
import 'package:schul_manager_2/core/legal_strings.dart';
import 'package:schul_manager_2/features/onboarding/initial_language_screen.dart';
import 'package:schul_manager_2/main.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  test(
    'explicit selection persists and cannot be inferred from default',
    () async {
      final p = LoginLanguagePreference();
      expect(await p.loadStored(), isNull);
      expect(await p.load(), 'system');
      await expectLater(p.confirmInitial('system'), throwsArgumentError);
      await p.confirmInitial('uk');
      expect(await LoginLanguagePreference().loadStored(), 'uk');
    },
  );
  for (final lang in AppStrings.languageNames.keys) {
    testWidgets(
      'all self-names, explicit continue, localized heading in $lang',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var selected = lang, confirmed = 0;
        await tester.pumpWidget(
          MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: StatefulBuilder(
              builder: (c, setState) => InitialLanguageScreen(
                selected: selected,
                saving: false,
                failed: false,
                onSelect: (v) => setState(() => selected = v),
                onContinue: () => confirmed++,
              ),
            ),
          ),
        );
        for (final entry in AppStrings.languageNames.entries) {
          final tile = find.byKey(ValueKey('first-language-${entry.key}'));
          await tester.ensureVisible(tile);
          expect(find.text(entry.value), findsOneWidget);
        }
        expect(confirmed, 0);
        final target = find.byKey(const ValueKey('first-language-uk'));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(selected, 'uk');
        expect(confirmed, 0);
        expect(
          find.text(
            const LoginStrings('uk')(LoginMessage.chooseInitialLanguage),
          ),
          findsOneWidget,
        );
        final next = find.byKey(const ValueKey('first-language-continue'));
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(confirmed, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'gated first launch confirms language before actual login gate; restart remembers it',
    (tester) async {
      if (!const bool.fromEnvironment('SKOLARY_OOBE_ENABLED') ||
          !const bool.fromEnvironment('SKOLARY_LEGAL_GATE_REQUIRED')) {
        return;
      }
      tester.binding.platformDispatcher.localeTestValue = const Locale('tr');
      addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
      await tester.pumpWidget(const JStudiosAccessGate());
      await tester.pumpAndSettle();
      expect(find.byType(InitialLanguageScreen), findsOneWidget);
      expect(
        tester
            .widget<InitialLanguageScreen>(find.byType(InitialLanguageScreen))
            .selected,
        'tr',
      );
      expect(await LoginLanguagePreference().loadStored(), isNull);
      expect(
        find.text(const LegalStrings('tr')(LegalMessage.unavailable)),
        findsNothing,
      );
      final target = find.byKey(const ValueKey('first-language-uk'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('first-language-continue'));
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(await LoginLanguagePreference().loadStored(), isNull);
      final appearanceNext = find.byKey(const ValueKey('oobe-next'));
      expect(appearanceNext, findsOneWidget);
      await tester.ensureVisible(appearanceNext);
      await tester.tap(appearanceNext);
      await tester.pumpAndSettle();
      expect(await LoginLanguagePreference().loadStored(), 'uk');
      expect(find.byType(InitialLanguageScreen), findsNothing);
      expect(
        find.text(const LegalStrings('uk')(LegalMessage.unavailable)),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(const JStudiosAccessGate());
      await tester.pumpAndSettle();
      expect(find.byType(InitialLanguageScreen), findsNothing);
      // A restart before the first authorized workspace remembers language,
      // but never persists the temporary design selection.
      expect(find.byKey(const ValueKey('oobe-next')), findsOneWidget);
      expect(await LoginLanguagePreference().loadStored(), 'uk');
      final skip = find.byKey(const ValueKey('oobe-close'));
      await tester.ensureVisible(skip);
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(
        find.text(const LegalStrings('uk')(LegalMessage.unavailable)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
