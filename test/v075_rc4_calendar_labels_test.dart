import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/timetable/calendar_page.dart';
import 'package:schul_manager_2/shared/l10n/calendar_locale.dart';

void main() {
  test('compact week/day labels are nonempty in all seven languages', () {
    for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
      final week = JStudiosV070Strings.text(language, 'shortWeekView');
      final day = JStudiosV070Strings.text(language, 'shortDayView');
      expect(week.isNotEmpty, true);
      expect(day.isNotEmpty, true);
      expect(week.length, lessThanOrEqualTo(7));
      expect(day.length, lessThanOrEqualTo(7));
    }
  });

  test('filter swipe hint exists for all supported languages', () {
    for (final language in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
      final hint = JStudiosV075RC2Locale.text(language, 'swipeFilters');
      expect(hint.isNotEmpty, true);
      expect(hint, isNot('swipeFilters'));
    }
  });
}
