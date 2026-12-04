import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:schul_manager_2/core/microsoft_auth.dart';

// Skolary by JStudios
// Version 0.3.4 - Secure Session Tests
//
// Keine echten Microsoft-Tokens oder Zugangsdaten.

class MemoryMicrosoftSessionStore implements MicrosoftSessionStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String newValue) async {
    value = newValue;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

String cachedSession({
  String userId = 'user-001',
  String refreshToken = 'old-test-refresh-token',
}) {
  return jsonEncode(
    CachedMicrosoftSession(
      tenantId: MicrosoftAuthService.tenantId,
      userId: userId,
      refreshToken: refreshToken,
    ).toJson(),
  );
}

http.Response jsonResponse(Map<String, dynamic> data, {int status = 200}) {
  return http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json'},
  );
}

MockClient mockMicrosoft({
  int tokenStatus = 200,
  String graphUserId = 'user-001',
  String refreshToken = 'new-test-refresh-token',
  bool graphUnauthorized = false,
}) {
  return MockClient((request) async {
    if (request.url.path.endsWith('/token')) {
      expect(request.bodyFields['grant_type'], 'refresh_token');

      expect(request.bodyFields['refresh_token'], 'old-test-refresh-token');

      if (tokenStatus != 200) {
        return jsonResponse({'error': 'invalid_grant'}, status: tokenStatus);
      }

      return jsonResponse({
        'access_token': 'fake-access-token',
        'refresh_token': refreshToken,
        'token_type': 'Bearer',
        'expires_in': 3600,
      });
    }

    if (request.url.path == '/v1.0/me') {
      expect(request.headers['Authorization'], 'Bearer fake-access-token');

      if (graphUnauthorized) {
        return jsonResponse({'error': 'Unauthorized'}, status: 401);
      }

      return jsonResponse({
        'id': graphUserId,
        'displayName': 'JStudios Test',
        'userPrincipalName': 'testperson@schule.example',
      });
    }

    return jsonResponse({'error': 'Not found'}, status: 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Microsoft Session v0.3.4', () {
    test('Ohne gespeicherte Sitzung ist Login erforderlich', () async {
      final store = MemoryMicrosoftSessionStore();

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: MockClient(
          (_) async => throw StateError('Kein Netzwerkaufruf erwartet.'),
        ),
      );

      addTearDown(auth.dispose);

      final user = await auth.restoreSession();

      expect(user, isNull);
      expect(store.value, isNull);
    });

    test('Gueltige Sitzung wird automatisch erneuert', () async {
      final store = MemoryMicrosoftSessionStore()..value = cachedSession();

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: mockMicrosoft(),
      );

      addTearDown(auth.dispose);

      final user = await auth.restoreSession();

      expect(user, isNotNull);
      expect(user!.id, 'user-001');
      expect(user.email, 'testperson@schule.example');
      expect(auth.sessionSaved, isTrue);

      final saved = CachedMicrosoftSession.fromJson(
        jsonDecode(store.value!) as Map<String, dynamic>,
      );

      expect(saved.refreshToken, 'new-test-refresh-token');
    });

    test('Anderes Microsoft-Objekt wird abgelehnt', () async {
      final store = MemoryMicrosoftSessionStore()..value = cachedSession();

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: mockMicrosoft(graphUserId: 'fremder-user-002'),
      );

      addTearDown(auth.dispose);

      final result = await auth.restoreSession();

      expect(result, isNull);
      expect(store.value, isNull);
    });

    test('Widerrufener Refresh-Token wird geloescht', () async {
      final store = MemoryMicrosoftSessionStore()..value = cachedSession();

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: mockMicrosoft(tokenStatus: 400),
      );

      addTearDown(auth.dispose);

      final result = await auth.restoreSession();

      expect(result, isNull);
      expect(store.value, isNull);
    });

    test('Serverfehler behaelt die sichere Sitzung', () async {
      final store = MemoryMicrosoftSessionStore()..value = cachedSession();

      final original = store.value;

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: mockMicrosoft(tokenStatus: 503),
      );

      addTearDown(auth.dispose);

      await expectLater(
        auth.restoreSession(),
        throwsA(isA<MicrosoftSessionException>()),
      );

      expect(store.value, original);
    });

    test('Beschaedigte Sitzung wird entfernt', () async {
      final store = MemoryMicrosoftSessionStore()..value = 'ungueltiges-json';

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: MockClient(
          (_) async => throw StateError('Kein Netzwerkaufruf erwartet.'),
        ),
      );

      addTearDown(auth.dispose);

      final result = await auth.restoreSession();

      expect(result, isNull);
      expect(store.value, isNull);
    });

    test('Abmelden entfernt den gespeicherten Token', () async {
      final store = MemoryMicrosoftSessionStore()..value = cachedSession();

      final auth = MicrosoftAuthService(
        sessionStore: store,
        client: MockClient(
          (_) async => throw StateError('Kein Netzwerkaufruf erwartet.'),
        ),
      );

      addTearDown(auth.dispose);

      await auth.signOut();

      expect(store.value, isNull);
      expect(auth.sessionSaved, isFalse);
    });
  });
}
