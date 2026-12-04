import 'package:flutter_appauth/flutter_appauth.dart';

// Skolary by JStudios
// v0.3.6 - Android Microsoft Authorization
//
// OAuth 2.0 Authorization Code Flow mit PKCE.
// Keine Passwoerter oder Client-Secrets in der App.

class AndroidAuthorizationTokens {
  const AndroidAuthorizationTokens({
    required this.accessToken,
    this.refreshToken,
  });

  final String accessToken;
  final String? refreshToken;
}

class AndroidMicrosoftAuth {
  const AndroidMicrosoftAuth();

  // Muss identisch mit AndroidManifest.xml und
  // der Microsoft-Entra-App-Registrierung sein.
  static const String redirectUri = 'com.jstudios.schulmanager://auth';

  Future<AndroidAuthorizationTokens> authorize({
    required String clientId,
    required String tenantId,
    required List<String> scopes,
  }) async {
    final discoveryUrl =
        'https://login.microsoftonline.com/'
        '$tenantId/v2.0/.well-known/openid-configuration';

    try {
      final response = await const FlutterAppAuth().authorizeAndExchangeCode(
        AuthorizationTokenRequest(
          clientId,
          redirectUri,
          discoveryUrl: discoveryUrl,
          scopes: scopes,
          promptValues: const ['select_account'],
        ),
      );

      final accessToken = response.accessToken;

      if (accessToken == null || accessToken.isEmpty) {
        throw StateError(
          'Microsoft hat kein gueltiges Zugriffstoken geliefert.',
        );
      }

      return AndroidAuthorizationTokens(
        accessToken: accessToken,
        refreshToken: response.refreshToken,
      );
    } on FlutterAppAuthUserCancelledException {
      throw StateError('Die Microsoft-Anmeldung wurde abgebrochen.');
    } on FlutterAppAuthPlatformException {
      // Keine Tokenantwort oder interne
      // Authentifizierungsdetails ins Log schreiben.
      throw StateError(
        'Die Android-Microsoft-Anmeldung ist fehlgeschlagen. '
        'Pruefe insbesondere den registrierten Redirect-URI, '
        'die Entra-App-Berechtigungen und die '
        'schulischen Zugriffsrichtlinien.',
      );
    }
  }
}
