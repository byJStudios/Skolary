import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

// Skolary by JStudios
// Version 0.3.2 - Access Control Security Tests
//
// Ausschliesslich kuenstliche Testschluessel.
// NIEMALS den echten privaten Admin-Schluessel
// in diese Datei eintragen.

const String testPublicKey = 'ebVWLo_mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ';

final Ed25519 algorithm = Ed25519();

String encodeBytes(List<int> bytes) {
  return base64UrlEncode(bytes).replaceAll('=', '');
}

MicrosoftUser fakeUser({
  String id = 'test-user-001',
  String tenantId = MicrosoftAuthService.tenantId,
  String email = 'testperson@schule.example',
}) {
  return MicrosoftUser(
    id: id,
    tenantId: tenantId,
    email: email,
    displayName: 'Test Person',
  );
}

Future<String> createTestLicense({
  String email = 'testperson@schule.example',
  String tenantId = MicrosoftAuthService.tenantId,
  DateTime? issuedAt,
  DateTime? expiresAt,
}) async {
  // Fester, oeffentlich bekannter Test-Seed.
  // Dieser Schluessel darf niemals produktiv
  // zum Ausstellen echter Lizenzen dienen.
  final seed = List<int>.generate(32, (index) => index + 1);

  final keyPair = await algorithm.newKeyPairFromSeed(seed);

  try {
    final now = DateTime.now().toUtc();

    final issued = issuedAt ?? now.subtract(const Duration(minutes: 5));

    final expires = expiresAt ?? now.add(const Duration(days: 30));

    final payload = <String, dynamic>{
      'v': 1,
      'id': 'automated-test-license',
      'tenant': tenantId,
      'email': email,
      'issued': issued.millisecondsSinceEpoch,
      'expires': expires.millisecondsSinceEpoch,
    };

    final payloadBytes = utf8.encode(jsonEncode(payload));

    final signature = await algorithm.sign(payloadBytes, keyPair: keyPair);

    return '${encodeBytes(payloadBytes)}.'
        '${encodeBytes(signature.bytes)}';
  } finally {
    keyPair.destroy();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Die meisten Tests pruefen die tatsaechliche
  // AccessControl-Klasse und benoetigen daher
  // den separat uebergebenen Test-Public-Key.
  final fixtureEnabled = AccessControl.trustedPublicKey == testPublicKey;

  setUp(() {
    // Jeder Test verwendet einen frischen
    // lokalen In-Memory-Datenspeicher.
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('Ed25519-Testschluessel', () {
    test('Der Test-Seed ergibt den erwarteten Public Key', () async {
      final keyPair = await algorithm.newKeyPairFromSeed(
        List<int>.generate(32, (index) => index + 1),
      );

      try {
        final publicKey = await keyPair.extractPublicKey();

        expect(encodeBytes(publicKey.bytes), testPublicKey);
      } finally {
        keyPair.destroy();
      }
    });
  });

  group('JStudios-Lizenzpruefung', () {
    test('Korrekt signierte Lizenz wird akzeptiert', () async {
      final access = AccessControl();
      final user = fakeUser();

      final license = await createTestLicense();

      expect(await access.verifyLicense(license, user), isTrue);
    }, skip: !fixtureEnabled);

    test('Falsche Microsoft-E-Mail wird abgelehnt', () async {
      final access = AccessControl();
      final license = await createTestLicense();

      final wrongUser = fakeUser(
        id: 'test-user-002',
        email: 'andereperson@schule.example',
      );

      expect(await access.verifyLicense(license, wrongUser), isFalse);
    }, skip: !fixtureEnabled);

    test('Falscher Microsoft-Tenant wird abgelehnt', () async {
      final access = AccessControl();
      final license = await createTestLicense();

      final wrongTenantUser = fakeUser(
        tenantId: '00000000-0000-0000-0000-000000000001',
      );

      expect(await access.verifyLicense(license, wrongTenantUser), isFalse);
    }, skip: !fixtureEnabled);

    test('Manipulierter Lizenzinhalt wird abgelehnt', () async {
      final access = AccessControl();
      final user = fakeUser();

      final license = await createTestLicense();
      final parts = license.split('.');

      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
      ) as Map<String, dynamic>;

      // Eine signierte Eigenschaft veraendern,
      // die den Konto- und Zeitabgleich nicht
      // beeinflusst. So pruefen wir wirklich
      // die kryptografische Integritaet.
      payload['id'] = 'manipulierte-lizenz';

      final modifiedPayload = encodeBytes(utf8.encode(jsonEncode(payload)));

      final tamperedLicense = '$modifiedPayload.${parts[1]}';

      expect(await access.verifyLicense(tamperedLicense, user), isFalse);
    }, skip: !fixtureEnabled);

    test('Abgelaufene Lizenz wird abgelehnt', () async {
      final access = AccessControl();
      final user = fakeUser();

      final now = DateTime.now().toUtc();

      final license = await createTestLicense(
        issuedAt: now.subtract(const Duration(days: 20)),
        expiresAt: now.subtract(const Duration(days: 1)),
      );

      expect(await access.verifyLicense(license, user), isFalse);
    }, skip: !fixtureEnabled);

    test('Lizenz mit zukuenftigem Ausstellungsdatum '
        'wird abgelehnt', () async {
      final access = AccessControl();
      final user = fakeUser();

      final now = DateTime.now().toUtc();

      final license = await createTestLicense(
        issuedAt: now.add(const Duration(days: 2)),
        expiresAt: now.add(const Duration(days: 10)),
      );

      expect(await access.verifyLicense(license, user), isFalse);
    }, skip: !fixtureEnabled);

    test('Ungueltiges Lizenzformat wird abgelehnt', () async {
      final access = AccessControl();
      final user = fakeUser();

      expect(
        await access.verifyLicense('kein-gueltiger-lizenzcode', user),
        isFalse,
      );

      expect(await access.verifyLicense('', user), isFalse);
    }, skip: !fixtureEnabled);

    test('Aktivierte Lizenz bleibt fuer das Konto '
        'lokal gespeichert', () async {
      final access = AccessControl();
      final user = fakeUser();

      expect(await access.hasValidSavedLicense(user), isFalse);

      final license = await createTestLicense();

      final activated = await access.activate(user, license);

      expect(activated, isTrue);

      expect(await access.hasValidSavedLicense(user), isTrue);
      // A new instance models a new login with the same device storage.
      expect(await AccessControl().hasValidSavedLicense(user), isTrue);

      // Anderes Microsoft-Objekt: eigener
      // lokaler Speicherbereich.
      final anotherProfile = fakeUser(id: 'test-user-999');

      expect(await access.hasValidSavedLicense(anotherProfile), isFalse);
    }, skip: !fixtureEnabled);
  });
}
