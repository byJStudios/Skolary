import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/microsoft_session_exception.dart';
import 'package:schul_manager_2/core/platform/browser_identity_session.dart';

const user = MicrosoftUser(
  id: 'student',
  tenantId: 'school',
  email: 'student@example.invalid',
  displayName: 'Synthetic Student',
);
const grant = BrowserIdentityGrant(
  tenantId: 'school',
  objectId: 'student',
  accessToken: 'synthetic',
);

class Transport implements BrowserIdentityTransport, BrowserAppFolderTransport {
  int calls = 0;
  bool? interactive;
  BrowserIdentityGrant response = grant;
  Future<BrowserIdentityGrant>? pending;
  Object? failure;
  @override
  Future<BrowserIdentityGrant> signIn() async => grant;
  @override
  Future<void> clear() async {}
  @override
  Future<BrowserIdentityGrant> acquireAppFolder({
    required String tenantId,
    required String objectId,
    required bool interactive,
  }) async {
    calls++;
    expect(tenantId, 'school');
    expect(objectId, 'student');
    this.interactive = interactive;
    if (failure != null) throw failure!;
    return pending ?? Future.value(response);
  }
}

void main() {
  late Transport transport;
  late BrowserIdentitySession session;
  setUp(() {
    transport = Transport();
    session = BrowserIdentitySession(
      transport: transport,
      expectedTenant: 'school',
      verifyGraph: (_) async => user,
    );
  });

  test(
    'unverified, foreign and signed-out identities cannot acquire cloud tokens',
    () async {
      await expectLater(
        session.acquireAppFolderToken(user),
        throwsA(isA<MicrosoftSessionException>()),
      );
      await session.signIn();
      const foreign = MicrosoftUser(
        id: 'other',
        tenantId: 'school',
        email: '',
        displayName: '',
      );
      await expectLater(
        session.acquireAppFolderToken(foreign),
        throwsA(isA<MicrosoftSessionException>()),
      );
      await session.signOut();
      await expectLater(
        session.acquireAppFolderToken(user),
        throwsA(isA<MicrosoftSessionException>()),
      );
      expect(transport.calls, 0);
    },
  );

  test('verified identity acquires only requested mode', () async {
    await session.signIn();
    expect(await session.acquireAppFolderToken(user), 'synthetic');
    expect(transport.interactive, isFalse);
    expect(
      await session.acquireAppFolderToken(user, interactive: true),
      'synthetic',
    );
    expect(transport.interactive, isTrue);
  });

  test(
    'foreign grant or sanitized transport failure never returns token',
    () async {
      await session.signIn();
      transport.response = const BrowserIdentityGrant(
        tenantId: 'school',
        objectId: 'other',
        accessToken: 'wrong-token',
      );
      await expectLater(
        session.acquireAppFolderToken(user),
        throwsA(isA<MicrosoftSessionException>()),
      );
      transport.failure = StateError('sensitive-token-fixture');
      await expectLater(
        session.acquireAppFolderToken(user),
        throwsA(
          isA<MicrosoftSessionException>().having(
            (e) => e.message,
            'message',
            isNot(contains('sensitive-token-fixture')),
          ),
        ),
      );
      expect(session.verifiedUser, same(user));
    },
  );

  test('overlapping cloud requests and signout are rejected', () async {
    await session.signIn();
    final pending = Completer<BrowserIdentityGrant>();
    transport.pending = pending.future;
    final first = session.acquireAppFolderToken(user);
    await expectLater(
      session.acquireAppFolderToken(user),
      throwsA(isA<MicrosoftSessionException>()),
    );
    await expectLater(
      session.signOut(),
      throwsA(isA<MicrosoftSessionException>()),
    );
    pending.complete(grant);
    expect(await first, 'synthetic');
    await session.signOut();
    expect(session.verifiedUser, isNull);
  });
}
