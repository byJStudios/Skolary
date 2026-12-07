import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/app_brand.dart';

void main() {
  test('Skolary product identity and localized store titles', () {
    expect(SkolaryBrand.fullName, 'Skolary by JStudios');
    expect(SkolaryBrand.abbreviation, 'Sk');
    expect(
      SkolaryBrand.displayName,
      SkolaryBrand.betaBuild ? 'Skolary (Beta)' : 'Skolary',
    );
    expect(SkolaryBrand.publicTitleDe.length, lessThanOrEqualTo(30));
    expect(SkolaryBrand.publicTitleEn.length, lessThanOrEqualTo(30));
  });

  test('Hosted beta branding does not change tester authorization flags', () {
    const tester = bool.fromEnvironment('SKOLARY_TESTER_BUILD');
    const hostedPilot =
        bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') &&
        bool.fromEnvironment('SKOLARY_PILOT_WEB');
    const stable = bool.fromEnvironment('SKOLARY_STABLE_BRANDING');
    expect(SkolaryBrand.betaBuild, !stable && (tester || hostedPilot));
    expect(AccessControl.testerBuild, tester);
    expect(
      SkolaryBrand.appTitle,
      !stable && (tester || hostedPilot)
          ? 'Skolary (Beta)'
          : 'Skolary by JStudios',
    );
  });

  test('Rebranding preserves installed and Windows storage identities', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final runner = File('windows/runner/Runner.rc').readAsStringSync();
    expect(
      gradle,
      contains('applicationId = "de.julian.schulmanager.schul_manager_2"'),
    );
    expect(
      gradle,
      contains(
        'manifestPlaceholders["jstudiosAppLabel"] = if (betaBranding) "Skolary (Beta)" else "Skolary"',
      ),
    );
    expect(manifest, contains('com.jstudios.schulmanager'));
    expect(runner, contains('VALUE "CompanyName", "de.julian.schulmanager"'));
    expect(runner, contains('VALUE "ProductName", "schul_manager_2"'));
    expect(runner, contains('VALUE "FileDescription", "Skolary"'));
  });
}
