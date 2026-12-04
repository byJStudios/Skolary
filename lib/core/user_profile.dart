import 'package:shared_preferences/shared_preferences.dart';

import 'microsoft_auth.dart';
import 'updates/profile_update_activity.dart';

class LocalUserProfile {
  const LocalUserProfile({
    required this.displayName,
    this.biography = '',
    this.country = 'DE',
  });

  final String displayName;
  final String biography;
  final String country;

  LocalUserProfile copyWith({
    String? displayName,
    String? biography,
    String? country,
  }) {
    return LocalUserProfile(
      displayName: displayName ?? this.displayName,
      biography: biography ?? this.biography,
      country: country ?? this.country,
    );
  }
}

class UserProfileRepository {
  UserProfileRepository({SharedPreferencesAsync? preferences})
    : _prefs = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  String _prefix(MicrosoftUser user) {
    return 'jstudios.profile.${user.tenantId}.${user.id}.';
  }

  Future<LocalUserProfile> load(MicrosoftUser user) =>
      ProfileUpdateActivity.run(user, () async {
        final prefix = _prefix(user);

        return LocalUserProfile(
          displayName:
              await _prefs.getString('${prefix}name') ?? user.displayName,
          biography: await _prefs.getString('${prefix}bio') ?? '',
          country: await _prefs.getString('${prefix}country') ?? 'DE',
        );
      });

  Future<void> save(MicrosoftUser user, LocalUserProfile profile) =>
      ProfileUpdateActivity.run(user, () async {
        final prefix = _prefix(user);

        await _prefs.setString('${prefix}name', profile.displayName);

        await _prefs.setString('${prefix}bio', profile.biography);

        await _prefs.setString('${prefix}country', profile.country);
      });
}

const europeanCountries = <String, String>{
  'AL': '🇦🇱 Albanien',
  'AD': '🇦🇩 Andorra',
  'BE': '🇧🇪 Belgien',
  'BA': '🇧🇦 Bosnien und Herzegowina',
  'BG': '🇧🇬 Bulgarien',
  'DK': '🇩🇰 Dänemark',
  'DE': '🇩🇪 Deutschland',
  'EE': '🇪🇪 Estland',
  'FI': '🇫🇮 Finnland',
  'FR': '🇫🇷 Frankreich',
  'GE': '🇬🇪 Georgien',
  'GR': '🇬🇷 Griechenland',
  'IE': '🇮🇪 Irland',
  'IS': '🇮🇸 Island',
  'IT': '🇮🇹 Italien',
  'HR': '🇭🇷 Kroatien',
  'LV': '🇱🇻 Lettland',
  'LI': '🇱🇮 Liechtenstein',
  'LT': '🇱🇹 Litauen',
  'LU': '🇱🇺 Luxemburg',
  'MT': '🇲🇹 Malta',
  'MD': '🇲🇩 Moldau',
  'MC': '🇲🇨 Monaco',
  'ME': '🇲🇪 Montenegro',
  'NL': '🇳🇱 Niederlande',
  'MK': '🇲🇰 Nordmazedonien',
  'NO': '🇳🇴 Norwegen',
  'AT': '🇦🇹 Österreich',
  'PL': '🇵🇱 Polen',
  'PT': '🇵🇹 Portugal',
  'RO': '🇷🇴 Rumänien',
  'RU': '🇷🇺 Russland',
  'SM': '🇸🇲 San Marino',
  'SE': '🇸🇪 Schweden',
  'CH': '🇨🇭 Schweiz',
  'RS': '🇷🇸 Serbien',
  'SK': '🇸🇰 Slowakei',
  'SI': '🇸🇮 Slowenien',
  'ES': '🇪🇸 Spanien',
  'CZ': '🇨🇿 Tschechien',
  'TR': '🇹🇷 Türkei',
  'UA': '🇺🇦 Ukraine',
  'HU': '🇭🇺 Ungarn',
  'VA': '🇻🇦 Vatikanstadt',
  'GB': '🇬🇧 Vereinigtes Königreich',
  'BY': '🇧🇾 Belarus',
  'CY': '🇨🇾 Zypern',
  'XK': '🇽🇰 Kosovo',
  'AM': '🇦🇲 Armenien',
  'AZ': '🇦🇿 Aserbaidschan',
};
