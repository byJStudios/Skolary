import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/data/timetable/untis_v3_configuration.dart';

void main() {
  UntisV3Configuration config({
    UntisEnvironment env = UntisEnvironment.integration,
    String tenant = '1234',
    Set<String> scopes = const {'openid', 'roster-core.readonly'},
    String redirect = 'https://example.invalid/untis/callback',
  }) => UntisV3Configuration(
    environment: env,
    tenantId: tenant,
    clientId: 'SyntheticClient',
    redirectUri: Uri.parse(redirect),
    approvedScopes: scopes,
  );
  Map<String, Object?> metadata() {
    const prefix =
        'https://api.integration.webuntis.dev/WebUntis/api/sso/v3/1234';
    return {
      'issuer': prefix,
      'authorization_endpoint': '$prefix/authorize',
      'token_endpoint': '$prefix/token',
      'jwks_uri': '$prefix/jwks',
      'code_challenge_methods_supported': ['S256'],
    };
  }

  test(
    'official v3 discovery and timetable endpoints are environment-specific',
    () {
      final c = config();
      expect(
        c.discoveryUri.toString(),
        'https://api.integration.webuntis.dev/WebUntis/api/sso/v3/1234/.well-known/openid-configuration',
      );
      expect(c.timetableUri.path, '/WebUntis/api/rest/extern/v3/timetable');
      expect(
        c.deletedPeriodsUri.path,
        '/WebUntis/api/rest/extern/v3/timetable/deleted-periods',
      );
      expect(c.periodUri.path, '/WebUntis/api/rest/extern/v3/timetable/period');
      expect(
        config(env: UntisEnvironment.production).timetableUri.host,
        'api.webuntis.com',
      );
    },
  );
  test('configuration accepts only explicit read-only scopes and OIDC', () {
    for (final s in [
      {'openid', 'untis-profile'},
      {'openid', 'roster-core.write'},
      {'roster-core.readonly'},
    ]) {
      expect(() => config(scopes: s), throwsArgumentError);
    }
    expect(() => config(tenant: '../other'), throwsArgumentError);
  });
  test('registered HTTPS callback required', () {
    for (final r in [
      'http://example.invalid/callback',
      'https://localhost/callback',
      'https://example.invalid/callback?x=1',
      'https://evil@example.invalid/callback',
      'https://example.invalid/callback#fragment',
    ]) {
      expect(() => config(redirect: r), throwsArgumentError);
    }
  });
  test('discovery pins tenant, host and PKCE capability', () {
    final c = config();
    c.verifyDiscovery(metadata());
    for (final entry in {
      'authorization_endpoint': 'https://other.invalid/authorize',
      'token_endpoint':
          'https://api.integration.webuntis.dev/WebUntis/api/sso/v3/5678/token',
      'issuer': 'https://api.webuntis.com/WebUntis/api/sso/v3/1234',
      'jwks_uri': 'https://other.invalid/jwks',
      'code_challenge_methods_supported': ['plain'],
    }.entries) {
      expect(
        () => c.verifyDiscovery(metadata()..[entry.key] = entry.value),
        throwsFormatException,
      );
    }
  });
}
