import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';

import 'central_pilot_authority_test.dart'
    show authorityKey, ownerKey, fixtureAuthorityPin, tenant, fixedNow;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  const oid = '11111111-1111-4111-8111-111111111111';
  const other = '22222222-2222-4222-8222-222222222222';
  Future<String> sign(
    Map<String, Object?> overrides, {
    bool owner = false,
  }) async {
    final key = await (owner ? ownerKey() : authorityKey());
    try {
      final raw = utf8.encode(
        jsonEncode({
          'v': 3,
          'issuer': CentralPilotAccountGrant.issuer,
          'id': CentralPilotLicense.encode(List<int>.filled(16, 7)),
          'tenant': tenant,
          'oid': oid,
          'issued': fixedNow.millisecondsSinceEpoch,
          'expires': fixedNow
              .add(const Duration(days: 1))
              .millisecondsSinceEpoch,
          ...overrides,
        }),
      );
      final sig = await Ed25519().sign(raw, keyPair: key);
      return '${CentralPilotLicense.encode(raw)}.${CentralPilotLicense.encode(sig.bytes)}';
    } finally {
      key.destroy();
    }
  }

  Future<CentralPilotAccountGrant?> verify(
    String code, {
    String id = oid,
    String tid = tenant,
  }) => CentralPilotAccountGrant.verify(
    code: code,
    authorityPin: fixtureAuthorityPin,
    tenant: tid,
    objectId: id,
    now: fixedNow,
  );
  test(
    'signed account grant is bound to stable oid and tenant, not mutable email',
    () async {
      final code = await sign({});
      expect((await verify(code))?.objectId, oid);
      expect(await verify(code, id: other), isNull);
      expect(await verify(code, tid: other), isNull);
      expect(
        await CentralPilotLicense.verify(
          code: code,
          authorityPin: fixtureAuthorityPin,
          tenant: tenant,
          email: 'fixture@example.invalid',
          now: fixedNow,
        ),
        isNull,
      );
    },
  );
  test(
    'code-free HTTP claim persists a signed grant and rejects other accounts',
    () async {
      final now = DateTime.now().toUtc();
      final code = await sign({
        'issued': now.millisecondsSinceEpoch,
        'expires': now.add(const Duration(hours: 12)).millisecondsSinceEpoch,
      });
      const user = MicrosoftUser(
        id: oid,
        tenantId: tenant,
        email: 'fixture@example.invalid',
        displayName: 'Fixture',
      );
      var status = 200;
      var grant = code;
      final client = MockClient((request) async {
        expect(request.url.path, '/v1/admission/claim');
        expect(request.method, 'POST');
        expect(request.followRedirects, isFalse);
        expect(request.body, isEmpty);
        expect(request.headers['authorization'], 'Bearer fixture.api.token');
        return http.Response(
          jsonEncode({
            'result': {'grant': grant},
          }),
          status,
        );
      });
      final access = AccessControl(centralHttpClient: client);
      expect(await access.hasValidSavedLicense(user), isFalse);
      status = 403;
      expect(await access.claimAccount(user, 'fixture.api.token'), isFalse);
      status = 503;
      await expectLater(
        access.claimAccount(user, 'fixture.api.token'),
        throwsStateError,
      );
      status = 200;
      grant = await sign({'oid': other});
      await expectLater(
        access.claimAccount(user, 'fixture.api.token'),
        throwsStateError,
      );
      expect(await access.hasValidSavedLicense(user), isFalse);
      grant = code;
      expect(await access.claimAccount(user, 'fixture.api.token'), isTrue);
      expect(await AccessControl().hasValidSavedLicense(user), isTrue);
      expect(
        await access.hasValidSavedLicense(
          const MicrosoftUser(
            id: other,
            tenantId: tenant,
            email: 'fixture@example.invalid',
            displayName: 'Other',
          ),
        ),
        isFalse,
      );
      expect(await access.activate(user, code), isFalse);
      client.close();
    },
    skip:
        !AccessControl.accountAdmissionEnabled ||
        AccessControl.centralAuthorityPublicKey != fixtureAuthorityPin,
  );
  test(
    'rejects wrong signature, expired, wrong purpose and added fields',
    () async {
      for (final changes in <Map<String, Object?>>[
        {'v': 2},
        {'issuer': CentralPilotLicense.issuer},
        {'email': 'fake@example.invalid'},
        {'expires': fixedNow.millisecondsSinceEpoch},
        {
          'expires': fixedNow
              .add(const Duration(days: 2))
              .millisecondsSinceEpoch,
        },
        {'oid': other},
        {
          'issued': fixedNow
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        },
      ]) {
        expect(await verify(await sign(changes)), isNull);
      }
      expect(await verify(await sign({}, owner: true)), isNull);
    },
  );
}
