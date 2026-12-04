import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/admin_panel.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

import 'access_control_test.dart'
    show createTestLicense, fakeUser, testPublicKey;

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
  test('ordinary account cannot read or use administration even if invoked directly', () async {
    final a = AccessControl();
    final user = fakeUser();
    expect(AccessControl.isAdmin(user), isFalse);
    await expectLater(a.localPublicKey(user), throwsStateError);
    await expectLater(a.issuedLicenses(user), throwsStateError);
    await expectLater(a.createAdminKey(user), throwsStateError);
    await expectLater(a.restoreAdminKey(user, 'invalid'), throwsStateError);
    await expectLater(a.exportPrivateKey(user), throwsStateError);
    await expectLater(
      a.issueLicense(admin: user, email: 'other@example.invalid', validDays: 2),
      throwsStateError,
    );
  });
  test(
    'tester compile gate overrides even the configured admin identity',
    () async {
      final a = AccessControl();
      if (AccessControl.testerBuild) {
        expect(AccessControl.hasConfiguredAdminId, isFalse);
        expect(AccessControl.isAdmin(admin), isFalse);
        await expectLater(a.localPublicKey(admin), throwsStateError);
        await expectLater(a.issuedLicenses(admin), throwsStateError);
        await expectLater(a.createAdminKey(admin), throwsStateError);
        await expectLater(
          a.restoreAdminKey(admin, 'invalid'),
          throwsStateError,
        );
        await expectLater(a.exportPrivateKey(admin), throwsStateError);
        await expectLater(
          a.issueLicense(
            admin: admin,
            email: 'other@example.invalid',
            validDays: 2,
          ),
          throwsStateError,
        );
      } else if (AccessControl.adminObjectId == id) {
        expect(AccessControl.isAdmin(admin), isTrue);
        expect(await a.issuedLicenses(admin), isEmpty);
      }
      if (AccessControl.trustedPublicKey == testPublicKey) {
        expect(
          await a.verifyLicense(await createTestLicense(), fakeUser()),
          isTrue,
        );
      }
    },
  );
  testWidgets('denied direct panel does not mount privileged screen', (
    tester,
  ) async {
    final user = AccessControl.testerBuild ? admin : fakeUser();
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosAdminPanel(
          admin: user,
          access: AccessControl(),
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('JStudios Admin Panel'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
