import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/pilot_directory_lookup.dart';

void main() {
  const tenant = '11111111-1111-4111-8111-111111111111';
  const ownerId = '22222222-2222-4222-8222-222222222222';
  const studentId = '33333333-3333-4333-8333-333333333333';
  const owner = MicrosoftUser(
    id: ownerId,
    tenantId: tenant,
    email: 'owner@school.invalid',
    displayName: 'Owner',
  );
  const target = 'l.example@school.invalid';
  late bool active;
  late List<http.Request> requests;
  late String returnedId;
  late String returnedUpn;
  late String returnedOwner;
  late int status;
  late bool loseSession;
  late String? rawBody;
  late http.Client client;
  late PilotDirectoryLookup lookup;

  setUp(() {
    active = true;
    requests = [];
    returnedId = studentId;
    returnedUpn = target;
    returnedOwner = ownerId;
    status = 200;
    loseSession = false;
    rawBody = null;
    client = MockClient((req) async {
      requests.add(req);
      expect(req.method, 'GET');
      expect(req.url.scheme, 'https');
      expect(req.url.host, 'graph.microsoft.com');
      expect(req.followRedirects, isFalse);
      expect(req.url.queryParameters, {
        r'$select': req.url.path == '/v1.0/me'
            ? 'id,userPrincipalName'
            : 'id,userPrincipalName,displayName',
      });
      expect(req.headers['authorization'], 'Bearer synthetic.fixture.token');
      if (req.url.path == '/v1.0/me') {
        return http.Response(
          jsonEncode({'id': returnedOwner, 'userPrincipalName': owner.email}),
          200,
        );
      }
      expect(req.url.pathSegments, ['v1.0', 'users', target]);
      if (loseSession) active = false;
      return http.Response(
        rawBody ??
            jsonEncode({
              'id': returnedId,
              'userPrincipalName': returnedUpn,
              'displayName': 'Synthetic Student',
            }),
        status,
      );
    });
    lookup = PilotDirectoryLookup(
      client: client,
      tenantId: tenant,
      ownerObjectId: ownerId,
      isActive: () => active,
    );
  });
  tearDown(() => client.close());

  Future<PilotDirectoryAccount> resolve({
    String address = target,
    MicrosoftUser user = owner,
    String token = 'synthetic.fixture.token',
  }) => lookup.resolveExact(owner: user, graphToken: token, address: address);
  Matcher reason(PilotDirectoryFailure value) => throwsA(
    isA<PilotDirectoryException>().having((e) => e.reason, 'reason', value),
  );

  test(
    'exact UPN and owner identity return only verified basic fields',
    () async {
      returnedUpn = target.toUpperCase();
      final result = await resolve(address: '  L.EXAMPLE@SCHOOL.INVALID  ');
      expect(result.tenantId, tenant);
      expect(result.objectId, studentId);
      expect(result.userPrincipalName, target);
      expect(requests.length, 2);
    },
  );
  test('invalid or inactive owner never contacts Graph', () async {
    active = false;
    await expectLater(resolve(), reason(PilotDirectoryFailure.inactiveOwner));
    active = true;
    await expectLater(
      resolve(
        user: const MicrosoftUser(
          id: studentId,
          tenantId: tenant,
          email: target,
          displayName: 'Other',
        ),
      ),
      reason(PilotDirectoryFailure.inactiveOwner),
    );
    await expectLater(
      resolve(
        user: const MicrosoftUser(
          id: ownerId,
          tenantId: studentId,
          email: target,
          displayName: 'Other tenant',
        ),
      ),
      reason(PilotDirectoryFailure.inactiveOwner),
    );
    expect(requests, isEmpty);
  });
  test(
    'reject malformed addresses, guest-style UPN and URL delimiters',
    () async {
      for (final value in [
        '',
        'not-an-address',
        'a/b@school.invalid',
        'a#EXT#@school.invalid',
        'a?x@school.invalid',
        'a@school.invalid\nb',
        'a@school.invalid#fragment',
      ]) {
        await expectLater(
          resolve(address: value),
          reason(PilotDirectoryFailure.invalidAddress),
        );
      }
      expect(requests, isEmpty);
    },
  );
  test('wrong token owner prevents directory lookup', () async {
    returnedOwner = studentId;
    await expectLater(
      resolve(),
      reason(PilotDirectoryFailure.unexpectedIdentity),
    );
    expect(requests.length, 1);
  });
  test('missing token fails without network', () async {
    await expectLater(
      resolve(token: ''),
      reason(PilotDirectoryFailure.permissionUnavailable),
    );
    expect(requests, isEmpty);
  });
  test('missing, forbidden and transient statuses remain distinct', () async {
    for (final code in [401, 403]) {
      status = code;
      await expectLater(
        resolve(),
        reason(PilotDirectoryFailure.permissionUnavailable),
      );
    }
    status = 404;
    await expectLater(resolve(), reason(PilotDirectoryFailure.notFound));
    for (final code in [302, 429, 503]) {
      status = code;
      await expectLater(resolve(), reason(PilotDirectoryFailure.unavailable));
    }
  });
  test('mismatched UPN or malformed object ID is not a match', () async {
    returnedUpn = 'i.example@school.invalid';
    await expectLater(
      resolve(),
      reason(PilotDirectoryFailure.unexpectedIdentity),
    );
    returnedUpn = target;
    for (final value in ['bogus', '00000000-0000-0000-0000-000000000000']) {
      returnedId = value;
      await expectLater(
        resolve(),
        reason(PilotDirectoryFailure.unexpectedIdentity),
      );
    }
  });
  test('malformed or oversized response is rejected', () async {
    for (final value in [
      'not JSON',
      '[]',
      jsonEncode({'id': studentId}),
      List.filled(33000, 'x').join(),
    ]) {
      rawBody = value;
      await expectLater(
        resolve(),
        reason(PilotDirectoryFailure.unexpectedIdentity),
      );
    }
  });
  test('session change during the read invalidates result', () async {
    loseSession = true;
    await expectLater(resolve(), reason(PilotDirectoryFailure.inactiveOwner));
  });
}
