import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:url_launcher/url_launcher.dart';

import '../android_microsoft_auth.dart';
import '../app_brand.dart';
import '../microsoft_session_exception.dart';
import '../microsoft_user.dart';
import 'microsoft_interactive_contract.dart';

String _randomValue(int length) {
  final random = Random.secure();

  final bytes = List<int>.generate(length, (_) => random.nextInt(256));

  return base64UrlEncode(bytes).replaceAll('=', '');
}

String _codeChallenge(String verifier) {
  final digest = sha256.convert(utf8.encode(verifier));

  return base64UrlEncode(digest.bytes).replaceAll('=', '');
}

Future<MicrosoftUser> signInWithPlatform({
  required String clientId,
  required String tenantId,
  required String scopes,
  required MicrosoftCodeExchange exchangeCode,
  required MicrosoftReadUser readUser,
  required MicrosoftSaveSession saveSession,
  required Future<void> Function() clearSession,
}) async {
  if (Platform.isAndroid) {
    final tokens = await const AndroidMicrosoftAuth().authorize(
      clientId: clientId,
      tenantId: tenantId,
      scopes: scopes.split(' '),
    );

    final user = await readUser(tokens.accessToken);
    final refreshToken = tokens.refreshToken;

    if (refreshToken != null && refreshToken.isNotEmpty) {
      await saveSession(user: user, refreshToken: refreshToken);
    } else {
      await clearSession();
    }

    return user;
  }

  if (!Platform.isWindows) {
    throw UnsupportedError(
      'Microsoft-Anmeldung ist derzeit '
      'nur unter Windows und Android implementiert.',
    );
  }

  HttpServer? server;
  StreamSubscription<HttpRequest>? subscription;

  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

    final redirectUri = 'http://localhost:${server.port}';

    final state = _randomValue(24);
    final verifier = _randomValue(48);
    final challenge = _codeChallenge(verifier);

    final callback = Completer<Uri>();

    subscription = server.listen((request) async {
      final query = request.uri.queryParameters;

      // Unbekannte oder fremde lokale Requests
      // duerfen die Anmeldung nicht abschliessen.
      if (query['state'] != state) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }

      if (!query.containsKey('code') && !query.containsKey('error')) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }

      request.response.headers.contentType = ContentType.html;

      request.response.write('''
<!doctype html>
<html lang="de">
<head>
  <meta charset="utf-8">
  <title>${SkolaryBrand.fullName}</title>
</head>
<body style="
  background:#101116;
  color:#ffffff;
  font-family:Segoe UI,Arial,sans-serif;
  padding:48px;
  text-align:center;
">
  <h2>Microsoft-Anmeldung verarbeitet</h2>
  <p>Du kannst dieses Fenster schließen
  und zum Skolary zurückkehren.</p>
</body>
</html>
''');

      await request.response.close();

      if (!callback.isCompleted) {
        callback.complete(request.uri);
      }
    });

    final authorizationUri = Uri.https(
      'login.microsoftonline.com',
      '/$tenantId/oauth2/v2.0/authorize',
      {
        'client_id': clientId,
        'response_type': 'code',
        'redirect_uri': redirectUri,
        'response_mode': 'query',
        'scope': scopes,
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'prompt': 'select_account',
      },
    );

    final launched = await launchUrl(
      authorizationUri,
      mode: LaunchMode.externalApplication,
    );

    if (!launched) {
      throw const MicrosoftSessionException(
        'Der Microsoft-Browser konnte '
        'nicht geoeffnet werden.',
      );
    }

    final callbackUri = await callback.future.timeout(
      const Duration(minutes: 3),
      onTimeout: () => throw const MicrosoftSessionException(
        'Die Microsoft-Anmeldung wurde '
        'nicht rechtzeitig abgeschlossen.',
      ),
    );

    final query = callbackUri.queryParameters;

    if (query['state'] != state) {
      throw const MicrosoftSessionException(
        'Die Sicherheitspruefung ist fehlgeschlagen.',
      );
    }

    if (query.containsKey('error')) {
      throw MicrosoftSessionException(
        'Microsoft-Anmeldung abgebrochen oder '
        'abgelehnt: ${query['error']}.',
      );
    }

    final code = query['code'];

    if (code == null || code.isEmpty) {
      throw const MicrosoftSessionException(
        'Kein Autorisierungscode empfangen.',
      );
    }

    final tokenData = await exchangeCode(
      code: code,
      verifier: verifier,
      redirectUri: redirectUri,
    );

    final accessToken = tokenData['access_token'];

    if (accessToken is! String || accessToken.isEmpty) {
      throw const MicrosoftSessionException(
        'Microsoft hat kein Zugriffstoken geliefert.',
      );
    }

    // Das Benutzerkonto wird ausschliesslich
    // aus dem authentifizierten Graph-Aufruf gelesen.
    final user = await readUser(accessToken);

    final refreshToken = tokenData['refresh_token'];

    if (refreshToken is String && refreshToken.isNotEmpty) {
      await saveSession(user: user, refreshToken: refreshToken);
    } else {
      // Falls die Schulrichtlinie keinen
      // Refresh-Token zulaesst, funktioniert
      // die aktuelle Sitzung trotzdem.
      await clearSession();
    }

    return user;
  } finally {
    await subscription?.cancel();
    await server?.close(force: true);
  }
}
