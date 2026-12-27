import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/core/product_analytics.dart';

import 'access_control_test.dart'
    show createTestLicense, encodeBytes, fakeUser, testPublicKey;

// Published RFC 8032 test vector, never a production signing key.
const fixtureAuthorityPin = '11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo';
const _fixtureAuthoritySeedHex =
    '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60';
const fixtureAdminId = '11111111-1111-4111-8111-111111111111';
final endpoint = Uri.parse(
  'https://authority.example.invalid/v1/admin/execute',
);
const tenant = MicrosoftAuthService.tenantId;
const recipient = 'fixture@example.invalid';
final fixedNow = DateTime.utc(2027, 1, 15, 12);
final algorithm = Ed25519();

Future<SimpleKeyPair> authorityKey() => algorithm.newKeyPairFromSeed([
  for (var i = 0; i < _fixtureAuthoritySeedHex.length; i += 2)
    int.parse(_fixtureAuthoritySeedHex.substring(i, i + 2), radix: 16),
]);

Future<SimpleKeyPair> ownerKey() =>
    algorithm.newKeyPairFromSeed(List<int>.generate(32, (i) => i + 1));

Future<Map<String, dynamic>> signedRecord(
  SimpleKeyPair key, {
  String email = recipient,
  String targetTenant = tenant,
  required DateTime issuedAt,
  int days = 30,
}) async {
  final issued = issuedAt.millisecondsSinceEpoch;
  final expires = issued + Duration(days: days).inMilliseconds;
  final payload = utf8.encode(
    jsonEncode({
      'v': 2,
      'issuer': CentralPilotLicense.issuer,
      'id': encodeBytes(List<int>.filled(16, 7)),
      'tenant': targetTenant,
      'email': email,
      'issued': issued,
      'expires': expires,
    }),
  );
  final signature = await algorithm.sign(payload, keyPair: key);
  return {
    'email': email,
    'issued': issued,
    'expires': expires,
    'license': [encodeBytes(payload), encodeBytes(signature.bytes)].join('.'),
  };
}

Future<List<dynamic>> checkEnvelope(http.Request request) async {
  expect(request.url, endpoint);
  expect(request.method, 'POST');
  final envelope = jsonDecode(request.body) as Map<String, dynamic>;
  expect(envelope.keys.toSet(), {'payload', 'signature'});
  final payload = CentralPilotLicense.decode(
    envelope['payload'] as String,
    2048,
  );
  final signature = CentralPilotLicense.decode(
    envelope['signature'] as String,
    86,
  );
  expect(
    await algorithm.verify(
      payload,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(
          CentralPilotLicense.decode(testPublicKey, 43),
          type: KeyPairType.ed25519,
        ),
      ),
    ),
    isTrue,
  );
  final command = jsonDecode(utf8.decode(payload)) as List<dynamic>;
  expect(command.length, 8);
  expect(command.sublist(0, 3), [1, 'skolary-pilot-admin-v1', tenant]);
  expect(CentralPilotLicense.decode(command[4] as String, 22).length, 16);
  expect(command[5], isA<int>());
  return command;
}

http.Response success(Map<String, dynamic> result) =>
    http.Response(jsonEncode({'result': result}), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SimpleKeyPair service;
  late SimpleKeyPair owner;

  setUp(() async {
    service = await authorityKey();
    owner = await ownerKey();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    service.destroy();
    owner.destroy();
  });

  CentralPilotAdminClient client(http.Client transport) =>
      CentralPilotAdminClient(
        endpoint: endpoint,
        tenant: tenant,
        ownerPin: testPublicKey,
        authorityPin: fixtureAuthorityPin,
        client: transport,
        clock: () => fixedNow,
      );

  test(
    'legacy authority retries only a version mismatch with a signed v2 read',
    () async {
      final commands = <List>[];
      final result = await client(
        MockClient((request) async {
          final command = await checkEnvelope(request);
          commands.add(command);
          if (command[3] == 'analytics_activity') {
            return http.Response('{"error":"invalid_or_expired_command"}', 403);
          }
          return success({
            'v': 2,
            'days': 7,
            'installations': 0,
            'activeAccounts': 0,
            'counts': {
              for (final metric in ProductMetric.values) metric.name: 0,
            },
            'daily': [
              for (var day = 20000; day < 20007; day++)
                {'day': day, 'users': 0, 'opens': 0},
            ],
            'byBuild': [],
            'byPlatform': [],
            'otherBuilds': 0,
          });
        }),
      ).analyticsSummary(owner, extended: true);
      expect(result.installations, 0);
      expect(commands.map((c) => c[3]), [
        'analytics_activity',
        'analytics_dashboard',
      ]);
      expect(commands.first[5], commands.last[5]);
      expect(commands.first[4], isNot(commands.last[4]));
    },
  );
  for (final (status, code) in [
    (403, 'unauthorized'),
    (403, 'forbidden'),
    (401, 'invalid_or_expired_command'),
    (400, 'invalid_command'),
    (503, 'analytics_detail_disabled'),
  ]) {
    test(
      'owner rejection $status $code does not negotiate a lower version',
      () async {
        var calls = 0;
        final service = client(
          MockClient((request) async {
            calls++;
            await checkEnvelope(request);
            return http.Response(jsonEncode({'error': code}), status);
          }),
        );
        await expectLater(
          service.analyticsSummary(owner, extended: true),
          throwsStateError,
        );
        expect(calls, 1);
      },
    );
  }
  test('analytics dashboard uses the existing signed owner protocol', () async {
    final summary = await client(
      MockClient((request) async {
        final command = await checkEnvelope(request);
        expect(command[3], 'analytics_dashboard');
        expect(command[6], isNull);
        expect(command[7], 90);
        return success({
          'v': 2,
          'days': 90,
          'activeAccounts': 1,
          'daily': [
            for (var i = 0; i < 90; i++)
              {
                'day': 20833 - 89 + i,
                'users': i == 89 ? 1 : 0,
                'opens': i == 89 ? 3 : 0,
              },
          ],
          'installations': 1,
          'counts': {
            for (final metric in ProductMetric.values)
              metric.name: metric == ProductMetric.opens ? 3 : 0,
          },
          'byPlatform': [
            {'platform': 'android', 'installations': 1},
          ],
          'byBuild': [
            {'build': 90, 'installations': 1},
          ],
          'otherBuilds': 0,
        });
      }),
    ).analyticsSummary(owner, days: 90);
    expect(summary.days, 90);
    expect(summary.activeAccounts, 1);
    expect(summary.installations, 1);
    expect(summary.counts[ProductMetric.opens], 3);
    expect(summary.daily.length, 90);
    expect(summary.daily.last.users, 1);
    expect(summary.daily.last.opens, 3);
  });

  test('public RFC test pin and independent v2 verification', () async {
    expect(
      encodeBytes((await service.extractPublicKey()).bytes),
      fixtureAuthorityPin,
    );
    final record = await signedRecord(service, issuedAt: fixedNow);
    final code = record['license'] as String;
    Future<CentralPilotLicense?> verify({
      String pin = fixtureAuthorityPin,
      String email = recipient,
      String targetTenant = tenant,
      DateTime? now,
      String? candidate,
      bool active = true,
    }) => CentralPilotLicense.verify(
      code: candidate ?? code,
      authorityPin: pin,
      tenant: targetTenant,
      email: email,
      now: now ?? fixedNow,
      requireActive: active,
    );
    expect((await verify())?.email, recipient);
    expect(await verify(pin: testPublicKey), isNull);
    expect(await verify(email: 'wrong@example.invalid'), isNull);
    expect(await verify(targetTenant: 'other-tenant'), isNull);
    expect(await verify(now: fixedNow.add(const Duration(days: 31))), isNull);
    expect(
      await verify(now: fixedNow.add(const Duration(days: 31)), active: false),
      isNotNull,
    );
    expect(
      await verify(now: fixedNow.subtract(const Duration(minutes: 6))),
      isNull,
    );
    expect(await verify(candidate: '$code!'), isNull);
    expect(
      await verify(candidate: await createTestLicense(email: recipient)),
      isNull,
    );
    final forged = await signedRecord(owner, issuedAt: fixedNow);
    expect(await verify(candidate: forged['license'] as String), isNull);
  });

  test(
    'admin sends a signed command and verifies the returned authority token',
    () async {
      final record = await signedRecord(service, issuedAt: fixedNow);
      final transport = MockClient((request) async {
        final command = await checkEnvelope(request);
        expect(command[3], 'issue');
        expect(command[6], recipient);
        expect(command[7], 30);
        return success(record);
      });
      final result = await client(transport).issue(owner, recipient, 30);
      expect(result.email, recipient);
      expect(result.code, record['license']);
    },
  );

  test('erased seats count without exposing identifying records', () async {
    final record = await signedRecord(service, issuedAt: fixedNow);
    final transport = MockClient((request) async {
      final command = await checkEnvelope(request);
      if (command[3] == 'erase') {
        expect(command[6], recipient);
        expect(
          command[7],
          encodeBytes(
            (await Sha256().hash(utf8.encode(record['license'] as String)))
                .bytes,
          ),
        );
        return success({'erased': true});
      }
      return success({
        'capacity': 100,
        'count': 2,
        'erased': 1,
        'users': [record],
      });
    });
    final c = client(transport);
    final state = await c.listState(owner);
    expect(state.consumed, 2);
    expect(state.records.single.email, recipient);
    expect(await c.erase(owner, state.records.single), isTrue);
    for (final erased in [-1, 0, '1']) {
      await expectLater(
        client(
          MockClient(
            (_) async => success({
              'capacity': 100,
              'count': 2,
              'erased': erased,
              'users': [record],
            }),
          ),
        ).listState(owner),
        throwsStateError,
      );
    }
  });

  test('registry list verifies all entries, including expired seats', () async {
    final old = await signedRecord(
      service,
      issuedAt: fixedNow.subtract(const Duration(days: 60)),
    );
    final transport = MockClient((request) async {
      final command = await checkEnvelope(request);
      expect(command[3], 'list');
      expect(command[6], isNull);
      expect(command[7], isNull);
      return success({
        'capacity': 100,
        'count': 1,
        'users': [old],
      });
    });
    expect((await client(transport).list(owner)).single.code, old['license']);
  });

  test(
    'invalid count, duplicate rows and altered signed metadata fail closed',
    () async {
      final record = await signedRecord(service, issuedAt: fixedNow);
      for (final malformed in [
        {
          'capacity': 100,
          'count': 2,
          'users': [record],
        },
        {
          'capacity': 100,
          'count': 2,
          'users': [record, record],
        },
        {
          'capacity': 100,
          'count': 1,
          'users': [
            {...record, 'expires': 1},
          ],
        },
        {
          'capacity': 101,
          'count': 1,
          'users': [record],
        },
      ]) {
        final c = client(MockClient((_) async => success(malformed)));
        await expectLater(c.list(owner), throwsStateError);
      }
      final wrong = await signedRecord(
        service,
        issuedAt: fixedNow,
        email: 'other@example.invalid',
      );
      await expectLater(
        client(MockClient((_) async => success(wrong)))
            .issue(owner, recipient, 30),
        throwsStateError,
      );
    },
  );

  test(
    'unauthorized signer never sends; transport errors do not yield a license',
    () async {
      var calls = 0;
      final c = client(
        MockClient((_) async {
          calls++;
          throw http.ClientException('synthetic offline');
        }),
      );
      await expectLater(c.issue(service, recipient, 30), throwsStateError);
      expect(calls, 0);
      await expectLater(c.issue(owner, recipient, 30), throwsStateError);
      expect(calls, 1);
      await expectLater(
        client(
          MockClient(
            (_) async => http.Response('synthetic secret diagnostics', 409),
          ),
        ).issue(owner, recipient, 30),
        throwsA(
          predicate(
            (Object error) =>
                error is StateError &&
                !error.toString().contains('synthetic secret diagnostics'),
          ),
        ),
      );
    },
  );

  test('invalid endpoint and identical signing pins are rejected', () {
    for (final uri in [
      Uri.parse('http://authority.example.invalid/v1/admin/execute'),
      Uri.parse('https://authority.example.invalid/wrong'),
      Uri.parse(
        'https://authority.example.invalid/v1/admin/execute?token=fixture',
      ),
    ]) {
      expect(
        () => CentralPilotAdminClient(
          endpoint: uri,
          tenant: tenant,
          ownerPin: testPublicKey,
          authorityPin: fixtureAuthorityPin,
        ),
        throwsStateError,
      );
    }
    expect(
      () => CentralPilotAdminClient(
        endpoint: endpoint,
        tenant: tenant,
        ownerPin: testPublicKey,
        authorityPin: testPublicKey,
      ),
      throwsStateError,
    );
  });

  final integrationEnabled =
      AccessControl.centralAuthorityEnabled &&
      AccessControl.centralAuthorityPublicKey == fixtureAuthorityPin &&
      AccessControl.centralAuthorityEndpoint == endpoint.toString() &&
      AccessControl.trustedPublicKey == testPublicKey &&
      AccessControl.adminObjectId == fixtureAdminId &&
      !AccessControl.testerBuild;

  if (integrationEnabled) {
    test('actual access control central mode never writes local issuance registry or accepts v1', () async {
      const admin = MicrosoftUser(
        id: fixtureAdminId,
        tenantId: tenant,
        email: 'admin@example.invalid',
        displayName: 'Synthetic admin',
      );
      final record = await signedRecord(
        service,
        issuedAt: DateTime.now().toUtc(),
      );
      var online = true;
      final transport = MockClient((request) async {
        if (!online) throw http.ClientException('synthetic offline');
        final command = await checkEnvelope(request);
        if (command[3] == 'list') {
          return success({
            'capacity': 100,
            'count': 1,
            'users': [record],
          });
        }
        return success(record);
      });
      final access = AccessControl(centralHttpClient: transport);
      await access.restoreAdminKey(
        admin,
        encodeBytes(List<int>.generate(32, (i) => i + 1)),
      );
      final issued = await access.issueLicense(
        admin: admin,
        email: recipient,
        validDays: 30,
      );
      expect(issued.license, record['license']);
      expect(
        (await access.issuedLicenses(admin)).single.license,
        issued.license,
      );
      expect(
        await SharedPreferencesAsync().getStringList(
          'jstudios.admin.issued.v1',
        ),
        isNull,
      );
      final user = fakeUser(email: recipient);
      expect(await access.activate(user, issued.license), isTrue);
      expect(
        await access.verifyLicense(
          await createTestLicense(email: recipient),
          user,
        ),
        isFalse,
      );
      online = false;
      await expectLater(
        access.issueLicense(admin: admin, email: recipient, validDays: 90),
        throwsStateError,
      );
      await expectLater(access.issuedLicenses(admin), throwsStateError);
      expect(
        await SharedPreferencesAsync().getStringList(
          'jstudios.admin.issued.v1',
        ),
        isNull,
      );
      expect(await access.hasValidSavedLicense(user), isTrue);
      await expectLater(access.issuedLicenses(user), throwsStateError);
    });
  }

  if (AccessControl.testerBuild &&
      AccessControl.centralAuthorityEnabled &&
      AccessControl.centralAuthorityPublicKey == fixtureAuthorityPin) {
    test('central tester build has no administrative path even with fixture identity and key', () async {
      const admin = MicrosoftUser(
        id: fixtureAdminId,
        tenantId: tenant,
        email: 'admin@example.invalid',
        displayName: 'Synthetic admin',
      );
      final record = await signedRecord(
        service,
        issuedAt: DateTime.now().toUtc(),
      );
      var networkCalls = 0;
      final access = AccessControl(
        centralHttpClient: MockClient((_) async {
          networkCalls++;
          return success(record);
        }),
      );
      expect(AccessControl.isAdmin(admin), isFalse);
      await expectLater(
        access.restoreAdminKey(
          admin,
          encodeBytes(List<int>.generate(32, (i) => i + 1)),
        ),
        throwsStateError,
      );
      await expectLater(access.issuedLicenses(admin), throwsStateError);
      await expectLater(
        access.issueLicense(admin: admin, email: recipient, validDays: 30),
        throwsStateError,
      );
      expect(networkCalls, 0);
      expect(
        await access.verifyLicense(
          record['license'] as String,
          fakeUser(email: recipient),
        ),
        isTrue,
      );
    });
  }

  test(
    'permanent approvals use explicit revision and ignore old code expiry',
    () async {
      final old = await signedRecord(
        service,
        issuedAt: fixedNow.subtract(const Duration(days: 60)),
        days: 30,
      );
      final record = {...old, 'approved': true};
      final ops = <String>[];
      final api = client(
        MockClient((request) async {
          final cmd = await checkEnvelope(request);
          final op = cmd[3] as String;
          ops.add(op);
          if (op == 'approval_list') {
            return success({
              'capacity': 100,
              'count': 1,
              'revision': 7,
              'users': [record],
            });
          }
          expect(cmd[6], recipient);
          expect(cmd[7], 7);
          if (op == 'approve') return success(record);
          if (op == 'revoke') return success({'revoked': true});
          throw StateError('Unexpected operation');
        }),
      );
      final state = await api.approvalState(owner);
      expect(state.revision, 7);
      expect(state.records.single.approved, isTrue);
      expect(
        state.records.single.expires,
        lessThan(fixedNow.millisecondsSinceEpoch),
      );
      expect(
        (await api.approve(owner, recipient, state.revision)).approved,
        isTrue,
      );
      expect(await api.revoke(owner, recipient, state.revision), isTrue);
      expect(ops, ['approval_list', 'approve', 'revoke']);
    },
  );

  test('approval list rejects omitted status and malformed revision', () async {
    final old = await signedRecord(service, issuedAt: fixedNow);
    for (final response in [
      {
        'capacity': 100,
        'count': 1,
        'revision': 0,
        'users': [old],
      },
      {
        'capacity': 100,
        'count': 1,
        'revision': -1,
        'users': [
          {...old, 'approved': true},
        ],
      },
    ]) {
      final api = client(MockClient((request) async => success(response)));
      await expectLater(api.approvalState(owner), throwsStateError);
    }
  });
}
