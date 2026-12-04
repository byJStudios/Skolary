import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

import 'access_control_test.dart' show encodeBytes, testPublicKey;
import 'central_pilot_authority_test.dart' as fixture;

Future<IssuedAccess> oldRecord(SimpleKeyPair key, DateTime now) async {
  final issued = now.subtract(const Duration(days: 1));
  final expires = now.add(const Duration(days: 30));
  final raw = utf8.encode(
    jsonEncode({
      'v': 1,
      'id': encodeBytes(List<int>.filled(16, 3)),
      'tenant': fixture.tenant,
      'email': fixture.recipient,
      'issued': issued.millisecondsSinceEpoch,
      'expires': expires.millisecondsSinceEpoch,
    }),
  );
  final signature = await Ed25519().sign(raw, keyPair: key);
  return IssuedAccess(
    email: fixture.recipient,
    issuedAt: issued,
    expiresAt: expires,
    license: [encodeBytes(raw), encodeBytes(signature.bytes)].join('.'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SimpleKeyPair owner;
  late SimpleKeyPair service;
  setUp(() async {
    owner = await fixture.ownerKey();
    service = await fixture.authorityKey();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    owner.destroy();
    service.destroy();
  });
  test(
    'migration checks old signature locally and demands preserved expiry',
    () async {
      final old = await oldRecord(owner, fixture.fixedNow);
      final replacement = await fixture.signedRecord(
        service,
        issuedAt: fixture.fixedNow,
      );
      var calls = 0;
      final client = CentralPilotAdminClient(
        endpoint: fixture.endpoint,
        tenant: fixture.tenant,
        ownerPin: testPublicKey,
        authorityPin: fixture.fixtureAuthorityPin,
        clock: () => fixture.fixedNow,
        client: MockClient((request) async {
          calls++;
          final command = await fixture.checkEnvelope(request);
          expect(command[3], 'migrate');
          expect(command[6], old.email);
          expect(command[7], old.license);
          return fixture.success(replacement);
        }),
      );
      final bad = await oldRecord(service, fixture.fixedNow);
      await expectLater(
        client.migrate(owner, old.email, bad.license),
        throwsStateError,
      );
      expect(calls, 0);
      final accepted = await client.migrate(owner, old.email, old.license);
      expect(accepted.expires, old.expiresAt.millisecondsSinceEpoch);
      expect(calls, 1);
      final shortClient = CentralPilotAdminClient(
        endpoint: fixture.endpoint,
        tenant: fixture.tenant,
        ownerPin: testPublicKey,
        authorityPin: fixture.fixtureAuthorityPin,
        clock: () => fixture.fixedNow,
        client: MockClient(
          (_) async => fixture.success(
            await fixture.signedRecord(
              service,
              issuedAt: fixture.fixedNow,
              days: 1,
            ),
          ),
        ),
      );
      await expectLater(
        shortClient.migrate(owner, old.email, old.license),
        throwsStateError,
      );
      expect(
        await LegacyPilotLicense.verify(
          code: old.license,
          ownerPin: testPublicKey,
          tenant: fixture.tenant,
          email: old.email,
          now: old.expiresAt,
        ),
        isNull,
      );
    },
  );
  if (AccessControl.centralAuthorityEnabled &&
      AccessControl.centralAuthorityPublicKey == fixture.fixtureAuthorityPin &&
      AccessControl.centralAuthorityEndpoint == fixture.endpoint.toString() &&
      AccessControl.trustedPublicKey == testPublicKey &&
      AccessControl.adminObjectId == fixture.fixtureAdminId &&
      !AccessControl.testerBuild) {
    test('actual central access migrates one verified local record without changing stored v1', () async {
      const admin = MicrosoftUser(
        id: fixture.fixtureAdminId,
        tenantId: fixture.tenant,
        email: 'admin@example.invalid',
        displayName: 'Fixture',
      );
      final now = DateTime.now().toUtc();
      final old = await oldRecord(owner, now);
      final newRecord = await fixture.signedRecord(service, issuedAt: now);
      final prefs = SharedPreferencesAsync();
      final rows = [jsonEncode(old.toJson())];
      await prefs.setStringList('jstudios.admin.issued.v1', rows);
      final access = AccessControl(
        centralHttpClient: MockClient((request) async {
          final command = await fixture.checkEnvelope(request);
          expect(command[3], 'migrate');
          return fixture.success(newRecord);
        }),
      );
      await access.restoreAdminKey(
        admin,
        encodeBytes(List<int>.generate(32, (i) => i + 1)),
      );
      final inventory = await access.legacyIssuedLicenses(admin);
      expect(inventory.single.license, old.license);
      final migrated = await access.migrateLegacyLicense(
        admin,
        inventory.single,
      );
      expect(migrated.license, newRecord['license']);
      expect(await prefs.getStringList('jstudios.admin.issued.v1'), rows);
    });
  }
}
