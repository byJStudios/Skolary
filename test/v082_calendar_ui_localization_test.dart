import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/l10n/calendar_ui_strings.dart';
import 'package:schul_manager_2/shared/widgets/clock_input.dart';
import 'package:schul_manager_2/shared/widgets/subject_picker.dart';

void main() {
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  test('all calendar messages preserve placeholders and valid Unicode', () {
    final de = CalendarUiStrings('de');
    final tokens = RegExp(r'\{[A-Za-z]+\}');
    for (final language in languages) {
      final strings = CalendarUiStrings(language);
      for (final key in CalendarUiMessage.values) {
        final value = strings(key);
        expect(value.trim(), isNotEmpty);
        expect(value.contains('\uFFFD'), isFalse);
        expect(
          tokens.allMatches(value).map((m) => m.group(0)).toSet(),
          tokens.allMatches(de(key)).map((m) => m.group(0)).toSet(),
        );
        final args = {
          for (final m in tokens.allMatches(value))
            m.group(0)!.replaceAll(RegExp(r'[{}]'), ''): 12,
        };
        expect(tokens.hasMatch(strings.format(key, args)), isFalse);
      }
    }
    expect(de.weekdayShort(DateTime(2026, 11, 23)), 'Mo');
    expect(
      CalendarUiStrings('ru').weekdayShort(DateTime(2026, 11, 23)),
      '\u041f\u043d',
    );
    expect(
      CalendarUiStrings('tr').weekdayShort(DateTime(2026, 11, 25)),
      '\u00c7a',
    );
    expect(de.date(DateTime(2026, 11, 28)), '28.11.2026');
    expect(CalendarUiStrings('en').date(DateTime(2026, 11, 28)), '11/28/2026');
    expect(de.netMinutes(60), '60 min \u00b7 1,33 UStd.');
    expect(CalendarUiStrings('en').netMinutes(60), contains('1.33'));
  });
  for (final language in languages) {
    testWidgets('localized calendar pickers: $language', (tester) async {
      final strings = CalendarUiStrings(language);
      int? time;
      JStudiosV075SubjectSelection? subject;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      time = await JStudiosV074ClockInput.show(
                        context,
                        470,
                        language: language,
                      );
                    },
                    child: const Text('clock'),
                  ),
                  TextButton(
                    onPressed: () async {
                      subject = await JStudiosV075SubjectPicker.show(
                        context,
                        subjects: const [],
                        allowUnassigned: true,
                        language: language,
                      );
                    },
                    child: const Text('subject'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('clock'));
      await tester.pumpAndSettle();
      expect(find.text(strings(CalendarUiMessage.clock)), findsOneWidget);
      await tester.tap(find.text(strings(CalendarUiMessage.apply)));
      await tester.pumpAndSettle();
      expect(time, 470);
      await tester.tap(find.text('subject'));
      await tester.pumpAndSettle();
      expect(
        find.text(strings(CalendarUiMessage.chooseSubject)),
        findsOneWidget,
      );
      await tester.tap(find.text(strings(CalendarUiMessage.unassignedSubject)));
      await tester.pumpAndSettle();
      expect(subject, isNotNull);
      expect(subject!.id, isNull);
    });
  }
}
