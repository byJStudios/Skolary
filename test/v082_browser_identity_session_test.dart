import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/microsoft_session_exception.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/platform/browser_identity_session.dart';

class _Transport
    implements
        BrowserIdentityTransport,
        BrowserRestoreTransport,
        BrowserCombinedSignInTransport {
  bool cached = false;
  int combined = 0;
  @override
  Future<BrowserIdentityGrant> signInWithOneDrive() async {
    combined++;
    return signIn();
  }

  int restores = 0;
  @override
  Future<BrowserIdentityGrant?> restore() async {
    restores++;
    if (failure != null) throw failure!;
    return cached ? grant : null;
  }

  BrowserIdentityGrant grant = const BrowserIdentityGrant(
    tenantId: 'school',
    objectId: 'student',
    accessToken: 'synthetic-token',
  );
  Future<BrowserIdentityGrant>? pending;
  Object? failure;
  int clears = 0;
  @override
  Future<BrowserIdentityGrant> signIn() async {
    if (failure != null) throw failure!;
    return pending ?? Future.value(grant);
  }

  @override
  Future<void> clear() async {
    clears++;
  }
}

void main() {
  const user = MicrosoftUser(
    id: 'student',
    tenantId: 'school',
    email: 'student@example.invalid',
    displayName: 'Synthetic Student',
  );
  late _Transport transport;
  late BrowserIdentitySession session;
  late int graphCalls;
  MicrosoftUser response = user;
  setUp(() {
    transport = _Transport();
    graphCalls = 0;
    response = user;
    session = BrowserIdentitySession(
      transport: transport,
      expectedTenant: 'school',
      verifyGraph: (token) async {
        graphCalls++;
        expect(token, 'synthetic-token');
        return response;
      },
    );
  });

  test(
    'restore verifies Graph identity and never opens interactive login',
    () async {
      expect(await session.restore(), isNull);
      expect(graphCalls, 0);
      transport.cached = true;
      expect(await session.restore(), same(user));
      expect(graphCalls, 1);
      expect(transport.restores, 2);
      expect(await session.restore(), same(user));
      expect(graphCalls, 1);
    },
  );

  test('transient restore failure retains cache and allows retry', () async {
    transport.cached = true;
    transport.failure = StateError('synthetic secret');
    await expectLater(
      session.restore(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    expect(transport.clears, 0);
    expect(session.verifiedUser, isNull);
    transport.failure = null;
    expect(await session.restore(), same(user));
  });

  test('restore refuses foreign identity before opening workspace', () async {
    transport.cached = true;
    transport.grant = const BrowserIdentityGrant(
      tenantId: 'foreign',
      objectId: 'student',
      accessToken: 'synthetic-token',
    );
    await expectLater(
      session.restore(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    expect(graphCalls, 0);
    expect(transport.clears, 1);
  });

  test(
    'combined explicit sign-in still checks Graph before opening workspace',
    () async {
      expect(await session.signIn(connectOneDrive: true), same(user));
      expect(transport.combined, 1);
      expect(graphCalls, 1);
      await session.signOut();
      expect(session.verifiedUser, isNull);
    },
  );
  test('verified identity is required and cleared on sign-out', () async {
    expect(session.verifiedUser, isNull);
    expect(await session.signIn(), same(user));
    expect(session.verifiedUser, same(user));
    expect(graphCalls, 1);
    await session.signOut();
    expect(session.verifiedUser, isNull);
    expect(transport.clears, 1);
  });

  test('wrong tenant never reaches Graph', () async {
    transport.grant = const BrowserIdentityGrant(
      tenantId: 'other',
      objectId: 'student',
      accessToken: 'synthetic-token',
    );
    await expectLater(
      session.signIn(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    expect(graphCalls, 0);
    expect(transport.clears, 1);
    expect(session.verifiedUser, isNull);
  });

  test('Graph account mismatch clears browser state', () async {
    response = const MicrosoftUser(
      id: 'other',
      tenantId: 'school',
      email: 'other@example.invalid',
      displayName: 'Other',
    );
    await expectLater(
      session.signIn(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    expect(graphCalls, 1);
    expect(transport.clears, 1);
    expect(session.verifiedUser, isNull);
  });

  test('transport failures never leak token or URL details', () async {
    transport.failure = StateError('sensitive-fixture-secret');
    await expectLater(
      session.signIn(),
      throwsA(
        isA<MicrosoftSessionException>().having(
          (e) => e.message,
          'message',
          isNot(contains('sensitive-fixture-secret')),
        ),
      ),
    );
    expect(transport.clears, 1);
  });

  test('overlapping interactive operations cannot replace a session', () async {
    final pending = Completer<BrowserIdentityGrant>();
    transport.pending = pending.future;
    final first = session.signIn();
    await expectLater(
      session.signIn(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    await expectLater(
      session.signOut(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    pending.complete(transport.grant);
    expect(await first, same(user));
    await expectLater(
      session.signIn(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    expect(graphCalls, 1);
  });
}
