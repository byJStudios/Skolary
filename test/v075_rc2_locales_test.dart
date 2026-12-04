import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/shared/l10n/calendar_locale.dart';

void main() {
  test('history labels exist for all seven supported languages', () {
    for (final language in AppSettingsController.languages) {
      for (final key in [
        'history',
        'semester',
        'year',
        'all',
        'days',
        'entries',
        'newest',
        'oldest',
        'empty',
        'oldNoTime',
        'manageOld',
      ]) {
        expect(
          JStudiosV075RC2Locale.text(language, key),
          isNot(key),
          reason: 'No $key for locale $language',
        );
      }
    }
  });
}
