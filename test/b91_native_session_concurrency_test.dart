import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

const _user = MicrosoftUser(
  id: '11111111-1111-4111-8111-111111111111',
  tenantId: MicrosoftAuthService.tenantId,
  email: 'fixture@school.invalid',
  displayName: 'Fixture',
);

class _MemorySession implements MicrosoftSessionStore {
  String? value = jsonEncode(
    const CachedMicrosoftSession(
      tenantId: MicrosoftAuthService.tenantId,
      userId: '11111111-1111-4111-8111-111111111111',
      refreshToken: 'fixture-refresh-0',
    ).toJson(),
  );

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

class _Fixture {
  final store = _MemorySession();
  final entered = Completer<void>();
  final release = Completer<void>();
  final seen = <String>[];

  MicrosoftAuthService service() =>
      MicrosoftAuthService(sessionStore: store, client: MockClient(_respond));

  Future<http.Response> _respond(http.Request request) async {
    if (request.method == 'POST') {
      expect(request.url.host, 'login.microsoftonline.com');
      final index = seen.length + 1;
      seen.add(request.bodyFields['refresh_token']!);
      if (index == 1) {
        entered.complete();
        await release.future;
      }
      return http.Response(
        jsonEncode({
          'access_token': 'fixture-access-$index',
          'refresh_token': 'fixture-refresh-$index',
          'expires_in': 3600,
        }),
        200,
      );
    }
    expect(request.url.host, 'graph.microsoft.com');
    return http.Response(
      jsonEncode({
        'id': _user.id,
        'userPrincipalName': _user.email,
        'displayName': _user.displayName,
      }),
      200,
    );
  }
}

void main() {
  test('native service instances serialize Graph refresh rotation', () async {
    final fixture = _Fixture();
    final a = fixture.service(), b = fixture.service();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final first = a.graphAccessTokenFor(_user);
    await fixture.entered.future;
    final second = b.graphAccessTokenFor(_user);
    await Future<void>.delayed(Duration.zero);
    expect(fixture.seen, ['fixture-refresh-0']);
    fixture.release.complete();
    expect(await first, 'fixture-access-1');
    expect(await second, 'fixture-access-2');
    expect(fixture.seen, ['fixture-refresh-0', 'fixture-refresh-1']);
    expect(
      CachedMicrosoftSession.fromJson(
        jsonDecode(fixture.store.value!) as Map<String, dynamic>,
      ).refreshToken,
      'fixture-refresh-2',
    );
  });

  test('sign-out cannot be undone by an in-flight Graph rotation', () async {
    final fixture = _Fixture();
    final a = fixture.service(), b = fixture.service();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final first = a.graphAccessTokenFor(_user);
    await fixture.entered.future;
    final signOut = b.signOut();
    await Future<void>.delayed(Duration.zero);
    fixture.release.complete();
    await first;
    await signOut;
    expect(fixture.store.value, isNull);
    await expectLater(
      a.graphAccessTokenFor(_user),
      throwsA(isA<MicrosoftSessionException>()),
    );
  });

  // Exercise the real Admission path in the configured synthetic build.
  // No real credentials or network calls are used.
  if (RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
      .hasMatch(const String.fromEnvironment('SKOLARY_ADMISSION_API_ID'))) {
    test('Graph and Admission share the same rotation transaction', () async {
      final fixture = _Fixture();
      final a = fixture.service(), b = fixture.service();
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      final first = a.graphAccessTokenFor(_user);
      await fixture.entered.future;
      final second = b.admissionAccessTokenFor(_user);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.seen, ['fixture-refresh-0']);
      fixture.release.complete();
      expect(await first, 'fixture-access-1');
      expect(await second, 'fixture-access-2');
      expect(fixture.seen, ['fixture-refresh-0', 'fixture-refresh-1']);
    });
  }
}
