import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';
import 'package:schul_manager_2/core/pilot_directory_lookup.dart';

import 'central_pilot_authority_test.dart'
    show
        authorityKey,
        ownerKey,
        fixtureAuthorityPin,
        tenant,
        fixedNow,
        endpoint,
        checkEnvelope,
        signedRecord,
        success;
import 'access_control_test.dart' show testPublicKey;

void main() {
  const oid = '12345678-1234-4234-8234-123456789abc';
  const other = '22345678-1234-4234-8234-123456789abc';
  const address = 'student@school.invalid';
  const resolved = PilotDirectoryAccount(
    tenantId: tenant,
    objectId: oid,
    userPrincipalName: address,
  );
  CentralPilotAdminClient makeClient(MockClient transport) =>
      CentralPilotAdminClient(
        endpoint: endpoint,
        tenant: tenant,
        ownerPin: testPublicKey,
        authorityPin: fixtureAuthorityPin,
        client: transport,
        clock: () => fixedNow,
      );

  test(
    'directory approval signs exact address, revision and immutable object id',
    () async {
      final owner = await ownerKey(), service = await authorityKey();
      addTearDown(owner.destroy);
      addTearDown(service.destroy);
      final record = await signedRecord(
        service,
        email: address,
        issuedAt: fixedNow,
      );
      final transport = MockClient((req) async {
        final cmd = await checkEnvelope(req);
        expect(cmd[3], 'approve_directory');
        expect(cmd[6], address);
        expect(cmd[7], [7, oid]);
        return success({...record, 'approved': true, 'oid': oid});
      });
      addTearDown(transport.close);
      final result = await makeClient(transport)
          .approveDirectory(owner, resolved, 7);
      expect(result.approved, isTrue);
      expect(result.objectId, oid);
      expect(result.email, address);
    },
  );

  test(
    'directory list distinguishes bound, pending and unapproved entries',
    () async {
      final owner = await ownerKey(), service = await authorityKey();
      addTearDown(owner.destroy);
      addTearDown(service.destroy);
      final bound = await signedRecord(
        service,
        email: address,
        issuedAt: fixedNow,
      );
      final pending = await signedRecord(
        service,
        email: 'pending@school.invalid',
        issuedAt: fixedNow,
      );
      final expired = await signedRecord(
        service,
        email: 'expired@school.invalid',
        issuedAt: fixedNow.subtract(const Duration(days: 60)),
      );
      final transport = MockClient((req) async {
        expect((await checkEnvelope(req))[3], 'approval_list');
        return success({
          'capacity': 100,
          'count': 3,
          'revision': 8,
          'users': [
            {...bound, 'approved': true, 'oid': oid},
            {...pending, 'approved': true, 'oid': null},
            {...expired, 'approved': false, 'oid': null},
          ],
        });
      });
      addTearDown(transport.close);
      final result = await makeClient(transport)
          .approvalState(owner, directoryApprovals: true);
      expect(result.revision, 8);
      expect(
        result.records.map((r) => [r.email, r.approved, r.objectId]).toList(),
        [
          ['expired@school.invalid', false, null],
          ['pending@school.invalid', true, null],
          [address, true, oid],
        ],
      );
    },
  );

  test(
    'directory list rejects absent, invalid or duplicate object identities',
    () async {
      final owner = await ownerKey(), service = await authorityKey();
      addTearDown(owner.destroy);
      addTearDown(service.destroy);
      final a = await signedRecord(service, email: address, issuedAt: fixedNow);
      final b = await signedRecord(
        service,
        email: 'other@school.invalid',
        issuedAt: fixedNow,
      );
      for (final users in [
        [
          {...a, 'approved': true},
        ],
        [
          {...a, 'approved': true, 'oid': 'bogus'},
        ],
        [
          {...a, 'approved': true, 'oid': oid},
          {...b, 'approved': true, 'oid': oid},
        ],
      ]) {
        final transport = MockClient(
          (_) async => success({
            'capacity': 100,
            'count': users.length,
            'revision': 0,
            'users': users,
          }),
        );
        try {
          await expectLater(
            makeClient(transport)
                .approvalState(owner, directoryApprovals: true),
            throwsStateError,
          );
        } finally {
          transport.close();
        }
      }
    },
  );

  test('approval must return exact resolved id and status', () async {
    final owner = await ownerKey(), service = await authorityKey();
    addTearDown(owner.destroy);
    addTearDown(service.destroy);
    final record = await signedRecord(
      service,
      email: address,
      issuedAt: fixedNow,
    );
    for (final invalid in [
      {...record, 'approved': true, 'oid': other},
      {...record, 'approved': true, 'oid': null},
      {...record, 'approved': false, 'oid': oid},
      {...record, 'approved': true},
    ]) {
      final transport = MockClient((_) async => success(invalid));
      try {
        await expectLater(
          makeClient(transport).approveDirectory(owner, resolved, 1),
          throwsStateError,
        );
      } finally {
        transport.close();
      }
    }
  });

  test(
    'different tenant or malformed identity fails before signing or HTTP',
    () async {
      final owner = await ownerKey();
      addTearDown(owner.destroy);
      final transport = MockClient(
        (_) async => throw StateError('no request expected'),
      );
      addTearDown(transport.close);
      for (final invalid in [
        const PilotDirectoryAccount(
          tenantId: 'wrong',
          objectId: oid,
          userPrincipalName: address,
        ),
        const PilotDirectoryAccount(
          tenantId: tenant,
          objectId: 'invalid',
          userPrincipalName: address,
        ),
        const PilotDirectoryAccount(
          tenantId: tenant,
          objectId: oid,
          userPrincipalName: 'not a UPN',
        ),
      ]) {
        await expectLater(
          makeClient(transport).approveDirectory(owner, invalid, 1),
          throwsFormatException,
        );
      }
      await expectLater(
        makeClient(transport).approveDirectory(owner, resolved, -1),
        throwsFormatException,
      );
    },
  );
}
