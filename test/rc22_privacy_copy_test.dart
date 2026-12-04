import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/app_settings.dart';

void main() {
  test(
    'V3 native and web privacy descriptions exist in every supported locale',
    () {
      for (final language in AppSettingsController.languages) {
        final strings = AppStrings(language);
        for (final key in ['privateHintV3', 'privateWebHintV3']) {
          final value = strings(key);
          expect(value, isNot(key));
          expect(value, contains('OneDrive'));
          expect(value, isNot(strings('privateHint')));
        }
      }
    },
  );
  test('German V3 descriptions distinguish signature and school uploads', () {
    const strings = AppStrings('de');
    expect(strings('privateHintV3'), contains('automatisch'));
    expect(
      strings('privateWebHintV3'),
      contains('ihr Upload ist in dieser Vorschau deaktiviert'),
    );
    expect(
      strings('privateWebHintV3'),
      contains('Unterschriftenvorlagen werden unabhängig davon'),
    );
  });
}
