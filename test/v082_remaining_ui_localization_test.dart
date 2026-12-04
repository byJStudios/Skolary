import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/features/profile/profile_editor.dart';
import 'package:schul_manager_2/shared/l10n/assessment_ui_strings.dart';
import 'package:schul_manager_2/shared/l10n/profile_ui_strings.dart';
import 'package:schul_manager_2/shared/l10n/profile_country_names.dart';
import 'package:schul_manager_2/shared/widgets/language_flag.dart';

void main() {
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  test(
    'assessment and profile strings preserve placeholders in all languages',
    () {
      final tokens = RegExp(r'\{[A-Za-z]+\}');
      for (final language in languages) {
        final assessment = AssessmentUiStrings(language);
        final profile = ProfileUiStrings(language);
        for (final key in AssessmentUiMessage.values) {
          expect(assessment(key).trim(), isNotEmpty);
          expect(
            tokens.allMatches(assessment(key)).map((m) => m.group(0)).toSet(),
            tokens
                .allMatches(AssessmentUiStrings('de')(key))
                .map((m) => m.group(0))
                .toSet(),
          );
        }
        for (final key in ProfileUiMessage.values) {
          expect(profile(key).trim(), isNotEmpty);
          expect(
            tokens.allMatches(profile(key)).map((m) => m.group(0)).toSet(),
            tokens
                .allMatches(ProfileUiStrings('de')(key))
                .map((m) => m.group(0))
                .toSet(),
          );
        }
      }
    },
  );
  test('localized countries cover every stored profile country code', () {
    for (final language in languages.skip(1)) {
      expect(
        localizedProfileCountryNames[language]!.keys.toSet(),
        europeanCountries.keys.toSet(),
      );
      for (final code in europeanCountries.keys) {
        expect(jstudiosCountryName(code, language: language), isNotEmpty);
      }
    }
    expect(jstudiosCountryName('DE'), 'Deutschland');
    expect(jstudiosCountryName('DE', language: 'en'), 'Germany');
    expect(jstudiosCountryName('DE', language: 'lb'), 'D\u00e4itschland');
    expect(jstudiosCountryName('PL', language: 'pl'), 'Polska');
    expect(
      jstudiosCountryName('UA', language: 'uk'),
      '\u0423\u043a\u0440\u0430\u0457\u043d\u0430',
    );
  });
  for (final language in languages) {
    testWidgets(
      'profile editor localized without modifying stored values: $language',
      (tester) async {
        final u = ProfileUiStrings(language);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<ProfileEditResult>(
                    context: context,
                    builder: (_) => JStudiosProfileEditor(
                      profile: const LocalUserProfile(
                        displayName: 'Test User',
                        country: 'LU',
                      ),
                      initialPhoto: null,
                      language: language,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text(u(ProfileUiMessage.edit)), findsOneWidget);
        expect(find.text(u(ProfileUiMessage.photoLocal)), findsOneWidget);
        expect(find.text('Test User'), findsOneWidget);
        expect(
          find.text(jstudiosCountryName('LU', language: language)),
          findsWidgets,
        );
        await tester.tap(find.text(u(ProfileUiMessage.cancel)));
        await tester.pumpAndSettle();
        expect(find.byType(JStudiosProfileEditor), findsNothing);
      },
    );
  }
}
