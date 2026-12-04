import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/central_pilot_authority.dart';

import 'access_control_test.dart' show testPublicKey;
import 'central_pilot_authority_test.dart' as fixture;

void main() {
  test(
    'planned keyring verifies both generations but not arbitrary signers',
    () async {
      final oldKey = await fixture.authorityKey();
      final nextKey = await Ed25519().newKeyPair();
      final unknown = await Ed25519().newKeyPair();
      final nextPin = CentralPilotLicense.encode(
        (await nextKey.extractPublicKey()).bytes,
      );
      try {
        final old = await fixture.signedRecord(
          oldKey,
          issuedAt: fixture.fixedNow,
        );
        final next = await fixture.signedRecord(
          nextKey,
          issuedAt: fixture.fixedNow,
          email: 'next@example.invalid',
        );
        final forged = await fixture.signedRecord(
          unknown,
          issuedAt: fixture.fixedNow,
        );
        Future<CentralPilotLicense?> verify(
          Map<String, dynamic> record,
          String primary,
          List<String> additional,
        ) => CentralPilotLicense.verify(
          code: record['license'] as String,
          authorityPin: primary,
          additionalPins: additional,
          tenant: fixture.tenant,
          email: record['email'] as String,
          now: fixture.fixedNow,
        );
        expect(
          await verify(old, nextPin, [fixture.fixtureAuthorityPin]),
          isNotNull,
        );
        expect(
          await verify(next, fixture.fixtureAuthorityPin, [nextPin]),
          isNotNull,
        );
        expect(await verify(next, fixture.fixtureAuthorityPin, []), isNull);
        expect(
          await verify(forged, nextPin, [fixture.fixtureAuthorityPin]),
          isNull,
        );
        expect(
          await verify(old, fixture.fixtureAuthorityPin, [
            fixture.fixtureAuthorityPin,
          ]),
          isNull,
        );
        expect(
          await verify(old, fixture.fixtureAuthorityPin, ['invalid']),
          isNull,
        );
        expect(
          CentralPilotLicense.validKeyring(
            nextPin,
            List.filled(4, fixture.fixtureAuthorityPin),
          ),
          isFalse,
        );
        final owner = await fixture.ownerKey();
        try {
          final c = CentralPilotAdminClient(
            endpoint: fixture.endpoint,
            tenant: fixture.tenant,
            ownerPin: testPublicKey,
            authorityPin: nextPin,
            additionalPins: [fixture.fixtureAuthorityPin],
            clock: () => fixture.fixedNow,
            client: MockClient((request) async {
              final cmd = await fixture.checkEnvelope(request);
              expect(cmd[3], 'list');
              return fixture.success({
                'capacity': 100,
                'count': 2,
                'users': [old, next],
              });
            }),
          );
          expect((await c.list(owner)).length, 2);
          expect(
            () => CentralPilotAdminClient(
              endpoint: fixture.endpoint,
              tenant: fixture.tenant,
              ownerPin: testPublicKey,
              authorityPin: nextPin,
              additionalPins: [testPublicKey],
            ),
            throwsStateError,
          );
        } finally {
          owner.destroy();
        }
      } finally {
        oldKey.destroy();
        nextKey.destroy();
        unknown.destroy();
      }
    },
  );
}
