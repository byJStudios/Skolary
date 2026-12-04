import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

import 'access_control_test.dart' show encodeBytes, fakeUser, testPublicKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '11111111-1111-4111-8111-111111111111';
  const admin = MicrosoftUser(
    id: id,
    tenantId: MicrosoftAuthService.tenantId,
    email: 'admin@example.invalid',
    displayName: 'Synthetic admin',
  );
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  test('local capacity is 100 distinct users', () {
    expect(AccessControl.maximumUsers, 100);
  });
  test(
    'new signatory import, 100 invitations, cap and renewal',
    () async {
      final a = AccessControl();
      final seed = encodeBytes(List<int>.generate(32, (i) => i + 1));
      expect(await a.localPublicKey(admin), isNull);
      await a.restoreAdminKey(admin, seed);
      expect(await a.localPublicKey(admin), testPublicKey);
      // Distinct instances share one local registry; concurrent issuance
      // must neither lose a record nor allocate the 101st slot.
      final records = await Future.wait([
        for (var i = 0; i < 99; i++)
          AccessControl().issueLicense(
            admin: admin,
            email: 'fixture$i@example.invalid',
            validDays: 30,
          ),
      ]);
      for (final record in [records.first, records.last]) {
        expect(
          await a.verifyLicense(record.license, fakeUser(email: record.email)),
          isTrue,
        );
      }
      final outcomes = await Future.wait([
        for (final email in [
          'fixture99@example.invalid',
          'overflow@example.invalid',
        ])
          AccessControl()
              .issueLicense(admin: admin, email: email, validDays: 30)
              .then<Object>((value) => value, onError: (Object error) => error),
      ]);
      expect(outcomes.whereType<IssuedAccess>(), hasLength(1));
      expect(outcomes.whereType<StateError>(), hasLength(1));
      expect((await a.issuedLicenses(admin)).length, 100);
      await expectLater(
        a.issueLicense(
          admin: admin,
          email: 'another-overflow@example.invalid',
          validDays: 30,
        ),
        throwsStateError,
      );
      final renewed = await a.issueLicense(
        admin: admin,
        email: 'fixture0@example.invalid',
        validDays: 90,
      );
      expect(
        await a.verifyLicense(
          renewed.license,
          fakeUser(email: 'fixture0@example.invalid'),
        ),
        isTrue,
      );
      expect((await a.issuedLicenses(admin)).length, 100);
    },
    skip:
        AccessControl.testerBuild ||
        AccessControl.adminObjectId != id ||
        AccessControl.trustedPublicKey != testPublicKey,
  );

  test(
    'parallel renewal is case-normalized and consumes one slot',
    () async {
      final a = AccessControl();
      await a.restoreAdminKey(
        admin,
        encodeBytes(List<int>.generate(32, (i) => i + 1)),
      );
      await Future.wait([
        a.issueLicense(
          admin: admin,
          email: ' SAME@example.invalid ',
          validDays: 30,
        ),
        AccessControl().issueLicense(
          admin: admin,
          email: 'same@example.invalid',
          validDays: 90,
        ),
      ]);
      final records = await a.issuedLicenses(admin);
      expect(records, hasLength(1));
      expect(records.single.email, 'same@example.invalid');
      expect(
        records.single.expiresAt.difference(records.single.issuedAt),
        const Duration(days: 90),
      );
    },
    skip:
        AccessControl.testerBuild ||
        AccessControl.adminObjectId != id ||
        AccessControl.trustedPublicKey != testPublicKey,
  );

  test(
    'malformed or duplicate local records fail closed without rewriting',
    () async {
      final a = AccessControl();
      await a.restoreAdminKey(
        admin,
        encodeBytes(List<int>.generate(32, (i) => i + 1)),
      );
      final record = await a.issueLicense(
        admin: admin,
        email: 'existing@example.invalid',
        validDays: 30,
      );
      final encoded = jsonEncode(record.toJson());
      const registry = 'jstudios.admin.issued.v1';
      final preferences = SharedPreferencesAsync();
      for (final damaged in [
        [encoded, '{'],
        [encoded, encoded],
      ]) {
        await preferences.setStringList(registry, damaged);
        await expectLater(a.issuedLicenses(admin), throwsStateError);
        await expectLater(
          a.issueLicense(
            admin: admin,
            email: 'new@example.invalid',
            validDays: 30,
          ),
          throwsStateError,
        );
        expect(await preferences.getStringList(registry), damaged);
      }
      await preferences.setStringList(registry, [encoded]);
      // The failed requests do not deadlock later healthy requests.
      await a.issueLicense(
        admin: admin,
        email: 'new@example.invalid',
        validDays: 30,
      );
      expect(await a.issuedLicenses(admin), hasLength(2));
    },
    skip:
        AccessControl.testerBuild ||
        AccessControl.adminObjectId != id ||
        AccessControl.trustedPublicKey != testPublicKey,
  );
}
