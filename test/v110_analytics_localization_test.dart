import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/l10n/analytics_strings.dart';

void main() {
  test('all supported analytics locales have complete distinct copy', () {
    const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
    for (final language in languages) {
      final strings = AnalyticsStrings(language);
      for (final message in AnalyticsMessage.values) {
        final text = strings(message);
        expect(text.trim(), isNotEmpty);
        expect(text.contains('\uFFFD'), isFalse);
      }
      expect(strings(AnalyticsMessage.retention), contains('90'));
      expect(strings(AnalyticsMessage.retention), contains('365'));
    }
    expect(
      languages.map((l) => AnalyticsStrings(l)(AnalyticsMessage.label)).toSet(),
      hasLength(7),
    );
    expect(
      const AnalyticsStrings('xx')(AnalyticsMessage.enable),
      const AnalyticsStrings('en')(AnalyticsMessage.enable),
    );
  });
}
