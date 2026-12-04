import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/core/pilot_directory_lookup.dart';

import 'microsoft_session_test.dart'
    show MemoryMicrosoftSessionStore, cachedSession, jsonResponse;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ownerId = '11111111-1111-4111-8111-111111111111';
  const studentId = '22222222-2222-4222-8222-222222222222';
  const owner = MicrosoftUser(
    id: ownerId,
    tenantId: MicrosoftAuthService.tenantId,
    email: 'owner@school.invalid',
    displayName: 'Owner',
  );
  const target = 'student@school.invalid';
  const hasFixtureOwner =
      String.fromEnvironment('JSTUDIOS_ADMIN_OBJECT_ID') == ownerId &&
      !bool.fromEnvironment('SKOLARY_TESTER_BUILD');

  late MemoryMicrosoftSessionStore store;
  late MicrosoftAuthService auth;
  late List<http.Request> calls;
  late int tokenStatus;
  late String scope;
  late String currentOwner;
  late bool active;
  late bool rotateSession;

  setUp(() {
    store = MemoryMicrosoftSessionStore()
      ..value = cachedSession(userId: ownerId);
    calls = [];
    tokenStatus = 200;
    scope = 'User.Read User.ReadBasic.All';
    currentOwner = ownerId;
    active = true;
    rotateSession = false;
    auth = MicrosoftAuthService(
      sessionStore: store,
      client: MockClient((req) async {
        calls.add(req);
        if (req.url.host == 'login.microsoftonline.com') {
          expect(req.method, 'POST');
          expect(req.followRedirects, isFalse);
          expect(
            req.url.path,
            '/${MicrosoftAuthService.tenantId}/oauth2/v2.0/token',
          );
          expect(req.bodyFields['client_id'], MicrosoftAuthService.clientId);
          expect(
            req.bodyFields['scope'],
            'https://graph.microsoft.com/User.Read https://graph.microsoft.com/User.ReadBasic.All',
          );
          return jsonResponse({
            'access_token': 'fixture.directory.token',
            'refresh_token': 'fixture.directory.rotation',
            'scope': scope,
          }, status: tokenStatus);
        }
        expect(req.url.host, 'graph.microsoft.com');
        expect(req.headers['authorization'], 'Bearer fixture.directory.token');
        if (req.url.path == '/v1.0/me') {
          return jsonResponse({
            'id': currentOwner,
            'userPrincipalName': owner.email,
          });
        }
        expect(req.url.pathSegments, ['v1.0', 'users', target]);
        if (rotateSession) {
          store.value = cachedSession(
            userId: ownerId,
            refreshToken: 'rotated-by-independent-sync',
          );
        }
        return jsonResponse({'id': studentId, 'userPrincipalName': target});
      }),
    );
  });
  tearDown(() => auth.dispose());

  Future<PilotDirectoryAccount> lookup([MicrosoftUser user = owner]) =>
      auth.lookupPilotDirectoryAccount(user, target, active: () => active);
  Matcher reason(PilotDirectoryFailure value) => throwsA(
    isA<PilotDirectoryException>().having((e) => e.reason, 'reason', value),
  );

  test(
    'unconfigured or tester owner cannot request directory permission',
    () async {
      if (hasFixtureOwner) return;
      await expectLater(lookup(), reason(PilotDirectoryFailure.inactiveOwner));
      expect(calls, isEmpty);
    },
  );
  if (!hasFixtureOwner) return;

  test('owner exact lookup uses separate least privilege scope, no persisted token', () async {
    final original = store.value;
    final result = await lookup();
    expect(result.objectId, studentId);
    expect(result.userPrincipalName, target);
    expect(calls.length, 3);
    expect(store.value, original);
  });
  test(
    'wrong account, changed session and inactive screen never authorize read',
    () async {
      await expectLater(
        lookup(
          const MicrosoftUser(
            id: studentId,
            tenantId: MicrosoftAuthService.tenantId,
            email: target,
            displayName: 'Student',
          ),
        ),
        reason(PilotDirectoryFailure.inactiveOwner),
      );
      active = false;
      await expectLater(lookup(), reason(PilotDirectoryFailure.inactiveOwner));
      active = true;
      store.value = cachedSession(userId: studentId);
      await expectLater(lookup(), reason(PilotDirectoryFailure.inactiveOwner));
      expect(calls, isEmpty);
    },
  );
  test(
    'consent refusal or omitted permission leaves primary session untouched',
    () async {
      final original = store.value;
      tokenStatus = 400;
      await expectLater(
        lookup(),
        reason(PilotDirectoryFailure.permissionUnavailable),
      );
      tokenStatus = 200;
      scope = 'User.Read';
      await expectLater(
        lookup(),
        reason(PilotDirectoryFailure.permissionUnavailable),
      );
      expect(
        calls.every((r) => r.url.host == 'login.microsoftonline.com'),
        isTrue,
      );
      expect(store.value, original);
    },
  );
  test(
    'Graph verifies actual owner; wrong identity never looks up recipient',
    () async {
      currentOwner = studentId;
      await expectLater(
        lookup(),
        reason(PilotDirectoryFailure.unexpectedIdentity),
      );
      expect(calls.length, 2);
    },
  );
  test(
    'concurrent primary session rotation invalidates directory result',
    () async {
      rotateSession = true;
      await expectLater(lookup(), reason(PilotDirectoryFailure.inactiveOwner));
      expect(store.value, contains('rotated-by-independent-sync'));
    },
  );
}
