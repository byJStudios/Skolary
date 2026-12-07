/// Display branding is intentionally separate from installed application identity.
abstract final class SkolaryBrand {
  static const productName = 'Skolary';
  // Branding is not an authorization decision. Hosted pilot builds must
  // match the PWA manifest without changing the existing account policy.
  static const stableBranding = bool.fromEnvironment('SKOLARY_STABLE_BRANDING');
  static const betaBuild =
      !stableBranding &&
      (bool.fromEnvironment('SKOLARY_TESTER_BUILD') ||
          (bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') &&
              bool.fromEnvironment('SKOLARY_PILOT_WEB')));
  static const displayName = betaBuild ? 'Skolary (Beta)' : productName;
  static const studioName = 'JStudios';
  static const brandSuffix = ' by $studioName';
  static const fullName = '$productName$brandSuffix';
  static const appTitle = betaBuild ? displayName : fullName;
  static const abbreviation = 'Sk';
  static const publicTitleDe = '$productName: Noten & Stundenplan';
  static const publicTitleEn = '$productName: Grades & Timetable';
}
