import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';

import 'central_pilot_authority_test.dart'
    show authorityKey, fixtureAuthorityPin, tenant, fixedNow;

class _BrokenBodyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(
        Stream<List<int>>.error(http.ClientException('fixture body failed')),
        403,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const user = MicrosoftUser(
    id: '12345678-1234-4234-8234-123456789abc',
    tenantId: tenant,
    email: 'renewal@example.invalid',
    displayName: 'Synthetic account',
  );
  const other = MicrosoftUser(
    id: '22345678-1234-4234-8234-123456789abc',
    tenantId: tenant,
    email: 'other@example.invalid',
    displayName: 'Other synthetic account',
  );

  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  if (!AccessControl.accountAdmissionEnabled) {
    test(
      'flag-off renewal never contacts admission or token provider',
      () async {
        final access = AccessControl(
          centralHttpClient: MockClient(
            (_) async => throw StateError('network'),
          ),
        );
        expect(
          await access.renewOrClaimAccount(user, () async {
            throw StateError('must not acquire token');
          }),
          isFalse,
        );
      },
    );
    return;
  }
  if (AccessControl.centralAuthorityPublicKey != fixtureAuthorityPin ||
      AccessControl.centralAuthorityEndpoint !=
          'https://authority.example.invalid/v1/admin/execute') {
    throw StateError('Use only the synthetic test authority configuration');
  }

  late DateTime clock;
  late int status;
  late int requests;
  late int tokenCalls;
  late String body;
  late bool transportFailure;
  late bool expireDuringRequest;
  late http.Client client;
  late AccessControl access;

  Future<String> sign(DateTime issued, {String? oid}) async {
    final key = await authorityKey();
    try {
      final raw = utf8.encode(
        jsonEncode({
          'v': 3,
          'issuer': CentralPilotAccountGrant.issuer,
          'id': CentralPilotLicense.encode(List<int>.filled(16, 9)),
          'tenant': tenant,
          'oid': oid ?? user.id,
          'issued': issued.millisecondsSinceEpoch,
          'expires': issued.add(const Duration(days: 1)).millisecondsSinceEpoch,
        }),
      );
      final signature = await Ed25519().sign(raw, keyPair: key);
      return [
        CentralPilotLicense.encode(raw),
        CentralPilotLicense.encode(signature.bytes),
      ].join('.');
    } finally {
      key.destroy();
    }
  }

  String envelope(String grant) => jsonEncode({
    'result': {'grant': grant},
  });
  Future<String> token() async {
    tokenCalls++;
    return 'fixture.api.token';
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    clock = fixedNow;
    status = 200;
    requests = 0;
    tokenCalls = 0;
    transportFailure = false;
    expireDuringRequest = false;
    body = envelope(await sign(clock));
    client = MockClient((request) async {
      requests++;
      expect(request.url.host, 'authority.example.invalid');
      expect(request.url.path, '/v1/admission/claim');
      expect(request.followRedirects, isFalse);
      if (expireDuringRequest) clock = fixedNow.add(const Duration(days: 1));
      if (transportFailure) throw http.ClientException('fixture offline');
      return http.Response(body, status);
    });
    access = AccessControl(centralHttpClient: client, grantClock: () => clock);
  });
  tearDown(() => client.close());

  Future<void> seed() async {
    expect(await access.claimAccount(user, 'fixture.api.token'), isTrue);
    requests = 0;
    tokenCalls = 0;
  }

  void due() => clock = fixedNow.add(const Duration(hours: 13));

  test('fresh signed cache does not acquire token or call server', () async {
    await seed();
    clock = fixedNow.add(const Duration(hours: 11));
    expect(await access.renewOrClaimAccount(user, token), isTrue);
    expect(requests, 0);
    expect(tokenCalls, 0);
  });

  test('renew ahead of expiry and persist the replacement grant', () async {
    await seed();
    due();
    body = envelope(await sign(clock));
    expect(await access.renewOrClaimAccount(user, token), isTrue);
    expect(requests, 1);
    expect(tokenCalls, 1);
    clock = fixedNow.add(const Duration(hours: 25));
    expect(await access.hasValidSavedLicense(user), isTrue);
    expect(await access.hasValidSavedLicense(other), isFalse);
  });

  test(
    'transient transport or service failure retains only valid cache',
    () async {
      await seed();
      due();
      for (final code in [429, 500, 502, 503, 504]) {
        status = code;
        expect(await access.renewOrClaimAccount(user, token), isTrue);
      }
      transportFailure = true;
      expect(await access.renewOrClaimAccount(user, token), isTrue);
      expect(
        await access.renewOrClaimAccount(user, () async {
          throw TimeoutException('fixture');
        }),
        isTrue,
      );
      expect(await access.hasValidSavedLicense(user), isTrue);
    },
  );

  test(
    'cache expiring during the request is not accepted on failure',
    () async {
      await seed();
      due();
      status = 503;
      expireDuringRequest = true;
      await expectLater(
        access.renewOrClaimAccount(user, token),
        throwsStateError,
      );
      expect(await access.hasValidSavedLicense(user), isFalse);
    },
  );

  test('definitive server refusal removes cached grant', () async {
    for (final code in [401, 403]) {
      clock = fixedNow;
      status = 200;
      body = envelope(await sign(clock));
      await seed();
      due();
      status = code;
      expect(await access.renewOrClaimAccount(user, token), isFalse);
      expect(await access.hasValidSavedLicense(user), isFalse);
      status = 503;
      await expectLater(
        access.renewOrClaimAccount(user, token),
        throwsStateError,
      );
    }
  });

  test('denial still removes cache when response body is broken', () async {
    await seed();
    due();
    final broken = _BrokenBodyClient();
    try {
      final next = AccessControl(
        centralHttpClient: broken,
        grantClock: () => clock,
      );
      expect(await next.renewOrClaimAccount(user, token), isFalse);
      expect(await access.hasValidSavedLicense(user), isFalse);
    } finally {
      broken.close();
    }
  });

  test(
    'no fallback for binding-required, malformed grant or registry change',
    () async {
      await seed();
      due();
      for (final code in [202, 400, 409]) {
        status = code;
        await expectLater(
          access.renewOrClaimAccount(user, token),
          throwsStateError,
        );
      }
      status = 200;
      body = envelope(await sign(clock, oid: other.id));
      await expectLater(
        access.renewOrClaimAccount(user, token),
        throwsStateError,
      );
      body = 'not JSON';
      await expectLater(
        access.renewOrClaimAccount(user, token),
        throwsFormatException,
      );
    },
  );

  test('missing or expired grant cannot survive temporary outage', () async {
    status = 503;
    await expectLater(
      access.renewOrClaimAccount(user, token),
      throwsStateError,
    );
    status = 200;
    await seed();
    clock = fixedNow.add(const Duration(days: 1));
    status = 503;
    await expectLater(
      access.renewOrClaimAccount(user, token),
      throwsStateError,
    );
    expect(await access.hasValidSavedLicense(user), isFalse);
  });
}
