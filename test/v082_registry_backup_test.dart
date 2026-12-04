import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';
import 'package:schul_manager_2/core/central_pilot_registry_backup.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

import 'access_control_test.dart' show encodeBytes, testPublicKey;
import 'central_pilot_authority_test.dart' as fixture;

Future<Map<String, dynamic>> snapshot(
  SimpleKeyPair key,
  String request,
  DateTime now,
  List<Map<String, dynamic>> rows, {
  String? signer,
  int version = 1,
  String tenant = fixture.tenant,
}) async {
  final raw = utf8.encode(
    jsonEncode({
      'v': version,
      'domain': CentralPilotRegistrySnapshot.domain,
      'tenant': tenant,
      'created': now.millisecondsSinceEpoch,
      'capacity': 100,
      'request': request,
      'signer': signer ?? encodeBytes((await key.extractPublicKey()).bytes),
      'records': rows,
    }),
  );
  final signature = await Ed25519().sign(raw, keyPair: key);
  return {
    'payload': encodeBytes(raw),
    'signature': encodeBytes(signature.bytes),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SimpleKeyPair service, owner;
  const password = 'Synthetic fixture password';
  final request = encodeBytes(List<int>.filled(16, 3));
  setUp(() async {
    service = await fixture.authorityKey();
    owner = await fixture.ownerKey();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    service.destroy();
    owner.destroy();
  });

  test(
    'version 3 snapshots retain unique account bindings and erased seats',
    () async {
      const oid = '11111111-1111-4111-8111-111111111111';
      final a = await fixture.signedRecord(service, issuedAt: fixture.fixedNow);
      final b = await fixture.signedRecord(
        service,
        email: 'second@example.invalid',
        issuedAt: fixture.fixedNow,
      );
      final rows = <Map<String, dynamic>>[
        {'seat': 1, 'erased': true},
        {'seat': 2, ...a, 'oid': oid},
        {'seat': 3, ...b},
      ];
      Future<CentralPilotRegistrySnapshot?> verify(
        List<Map<String, dynamic>> rows,
        int version,
      ) async => CentralPilotRegistrySnapshot.verify(
        envelope: await snapshot(
          service,
          request,
          fixture.fixedNow,
          rows,
          version: version,
        ),
        authorityPin: fixture.fixtureAuthorityPin,
        tenant: fixture.tenant,
        now: fixture.fixedNow,
        expectedRequest: request,
      );
      expect((await verify(rows, 3))?.count, 3);
      expect(await verify(rows, 2), isNull);
      expect(
        await verify([
          rows[0],
          rows[1],
          {...rows[2], 'oid': oid},
        ], 3),
        isNull,
      );
      expect(
        await verify([
          rows[0],
          {...rows[1], 'oid': 'invalid'},
          rows[2],
        ], 3),
        isNull,
      );
    },
  );
  test('version 2 snapshots preserve anonymous consumed seats', () async {
    final record = await fixture.signedRecord(
      service,
      issuedAt: fixture.fixedNow,
    );
    final rows = <Map<String, dynamic>>[
      {'seat': 1, 'erased': true},
      {'seat': 2, ...record},
    ];
    Future<CentralPilotRegistrySnapshot?> verify(
      Map<String, dynamic> envelope,
    ) => CentralPilotRegistrySnapshot.verify(
      envelope: envelope,
      authorityPin: fixture.fixtureAuthorityPin,
      tenant: fixture.tenant,
      now: fixture.fixedNow,
      expectedRequest: request,
    );
    final good = await snapshot(
      service,
      request,
      fixture.fixedNow,
      rows,
      version: 2,
    );
    expect((await verify(good))?.count, 2);
    expect(
      await verify(await snapshot(service, request, fixture.fixedNow, rows)),
      isNull,
    );
    expect(
      await verify(
        await snapshot(service, request, fixture.fixedNow, [
          {'seat': 1, 'erased': true, 'email': 'leak@example.invalid'},
          rows[1],
        ], version: 2),
      ),
      isNull,
    );
    expect(
      await verify(
        await snapshot(service, request, fixture.fixedNow, [
          {'seat': 2, 'erased': true},
        ], version: 2),
      ),
      isNull,
    );
  });

  test(
    'complete registry snapshot verifies request, signer and every seat',
    () async {
      final row = await fixture.signedRecord(
        service,
        issuedAt: fixture.fixedNow,
      );
      final rows = [
        {'seat': 1, ...row},
      ];
      Future<CentralPilotRegistrySnapshot?> verify(
        Object? envelope, {
        String? nonce,
        DateTime? now,
      }) => CentralPilotRegistrySnapshot.verify(
        envelope: envelope,
        authorityPin: fixture.fixtureAuthorityPin,
        tenant: fixture.tenant,
        now: now ?? fixture.fixedNow,
        expectedRequest: nonce,
      );
      final good = await snapshot(service, request, fixture.fixedNow, rows);
      expect((await verify(good, nonce: request))?.count, 1);
      expect(
        await verify(good, nonce: encodeBytes(List<int>.filled(16, 4))),
        isNull,
      );
      expect(
        await verify(
          good,
          nonce: request,
          now: fixture.fixedNow.add(const Duration(minutes: 6)),
        ),
        isNull,
      );
      expect(
        await verify(
          good,
          now: fixture.fixedNow.add(const Duration(days: 365)),
        ),
        isNotNull,
      );
      expect(
        await verify(await snapshot(owner, request, fixture.fixedNow, rows)),
        isNull,
      );
      expect(
        await verify(
          await snapshot(service, request, fixture.fixedNow, [
            {'seat': 2, ...row},
          ]),
        ),
        isNull,
      );
      expect(
        await verify(
          await snapshot(service, request, fixture.fixedNow, [
            ...rows,
            {'seat': 2, ...row},
          ]),
        ),
        isNull,
      );
      expect(
        await verify(
          await snapshot(service, request, fixture.fixedNow, [
            {...rows.single, 'expires': 0},
          ]),
        ),
        isNull,
      );
      expect(
        await verify(
          await snapshot(
            service,
            request,
            fixture.fixedNow,
            rows,
            tenant: 'wrong',
          ),
        ),
        isNull,
      );
      expect(
        await verify({
          ...good,
          'signature': encodeBytes(List<int>.filled(64, 0)),
        }),
        isNull,
      );
      final client = CentralPilotAdminClient(
        endpoint: fixture.endpoint,
        tenant: fixture.tenant,
        ownerPin: testPublicKey,
        authorityPin: fixture.fixtureAuthorityPin,
        clock: () => fixture.fixedNow,
        client: MockClient((request) async {
          final command = await fixture.checkEnvelope(request);
          expect(command[3], 'snapshot');
          expect(command[6], isNull);
          expect(command[7], isNull);
          return fixture.success(
            await snapshot(
              service,
              command[4] as String,
              fixture.fixedNow,
              rows,
            ),
          );
        }),
      );
      expect((await client.snapshot(owner)).count, 1);
    },
  );

  test('encrypted registry file is authenticated, bounded and independently verifiable', () async {
    final row = await fixture.signedRecord(service, issuedAt: fixture.fixedNow);
    final good = await snapshot(service, request, fixture.fixedNow, [
      {'seat': 1, ...row},
    ]);
    final checked = (await CentralPilotRegistrySnapshot.verify(
      envelope: good,
      authorityPin: fixture.fixtureAuthorityPin,
      tenant: fixture.tenant,
      now: fixture.fixedNow,
    ))!;
    final codec = CentralPilotRegistryBackupCodec();
    final bytes = await codec.encode(checked, password);
    final text = utf8.decode(bytes);
    expect(text, isNot(contains(fixture.recipient)));
    expect(text, isNot(contains(good['payload'] as String)));
    Future<CentralPilotRegistrySnapshot> decode(
      Uint8List data, {
      String pw = password,
      String tenant = fixture.tenant,
    }) => codec.decode(
      bytes: data,
      password: pw,
      authorityPin: fixture.fixtureAuthorityPin,
      tenant: tenant,
      now: fixture.fixedNow.add(const Duration(days: 1)),
    );
    final restored = await decode(bytes);
    expect(restored.count, 1);
    expect(restored.payload, checked.payload);
    await expectLater(
      decode(bytes, pw: 'Different fixture password'),
      throwsFormatException,
    );
    await expectLater(
      decode(bytes, tenant: 'wrong-tenant'),
      throwsFormatException,
    );
    final changed = jsonDecode(text) as Map<String, dynamic>;
    final cipher = base64Decode(changed['ciphertext'] as String);
    cipher[0] ^= 1;
    changed['ciphertext'] = base64Encode(cipher);
    await expectLater(
      decode(Uint8List.fromList(utf8.encode(jsonEncode(changed)))),
      throwsFormatException,
    );
    await expectLater(codec.encode(checked, 'short'), throwsFormatException);
    await expectLater(
      decode(Uint8List(CentralPilotRegistryBackupCodec.maxFileBytes + 1)),
      throwsFormatException,
    );
  });

  if (AccessControl.centralAuthorityEnabled &&
      AccessControl.centralAuthorityPublicKey == fixture.fixtureAuthorityPin &&
      AccessControl.centralAuthorityEndpoint == fixture.endpoint.toString() &&
      AccessControl.trustedPublicKey == testPublicKey &&
      AccessControl.adminObjectId == fixture.fixtureAdminId) {
    test('actual access control owner backup and offline verification, tester denied', () async {
      const admin = MicrosoftUser(
        id: fixture.fixtureAdminId,
        tenantId: fixture.tenant,
        email: 'admin@example.invalid',
        displayName: 'Fixture',
      );
      var requests = 0;
      final access = AccessControl(
        centralHttpClient: MockClient((request) async {
          requests++;
          final command = await fixture.checkEnvelope(request);
          expect(command[3], 'snapshot');
          return fixture.success(
            await snapshot(
              service,
              command[4] as String,
              DateTime.now().toUtc(),
              [],
            ),
          );
        }),
      );
      if (AccessControl.testerBuild) {
        await expectLater(
          access.createRegistryBackup(admin, password),
          throwsStateError,
        );
        await expectLater(
          access.verifyRegistryBackup(admin, Uint8List(1), password),
          throwsStateError,
        );
        expect(requests, 0);
      } else {
        await access.restoreAdminKey(
          admin,
          encodeBytes(List<int>.generate(32, (i) => i + 1)),
        );
        final backup = await access.createRegistryBackup(admin, password);
        expect(backup.count, 0);
        final result = await access.verifyRegistryBackup(
          admin,
          backup.bytes,
          password,
        );
        expect(result.count, 0);
        expect(requests, 1);
      }
    });
  }
}
