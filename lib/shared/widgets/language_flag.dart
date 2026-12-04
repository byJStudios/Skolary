import 'package:country_flags/country_flags.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/user_profile.dart';
import '../l10n/profile_country_names.dart';

// Skolary by JStudios
// v0.3.6 - Plattformunabhaengige Flaggen

class JStudiosFlag extends StatelessWidget {
  const JStudiosFlag({
    super.key,
    required this.code,
    this.size = 28,
    this.circular = false,
  });

  final String code;
  final double size;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    final countryCode = code.toUpperCase();

    final validCode = europeanCountries.containsKey(countryCode)
        ? countryCode
        : 'DE';

    return CountryFlag.fromCountryCode(
      validCode,
      theme: ImageTheme(
        width: size,
        height: circular ? size : size * 0.68,
        shape: circular ? Circle() : RoundedRectangle(3),
      ),
    );
  }
}

// Die bestehenden Laenderdaten enthalten
// bisher "Flaggen-Emoji + Landesname".
//
// Wir lesen nur den Landesnamen aus.
// Die gespeicherten Daten bleiben unveraendert.
String jstudiosCountryName(String code, {String language = 'de'}) {
  final upper = code.toUpperCase();
  final localized = localizedProfileCountryNames[language]?[upper];
  if (localized != null) return localized;
  final entry = europeanCountries[upper];

  if (entry == null) return code.toUpperCase();

  final separator = entry.indexOf(' ');

  if (separator < 0) return entry;

  return entry.substring(separator + 1);
}
