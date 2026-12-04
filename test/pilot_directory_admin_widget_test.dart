import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/admin_panel.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/core/pilot_directory_lookup.dart';

const admin = MicrosoftUser(
  id: '11111111-1111-4111-8111-111111111111',
  tenantId: MicrosoftAuthService.tenantId,
  email: 'owner@school.invalid',
  displayName: 'Owner',
);
const target = 'student@school.invalid';
const objectId = '22222222-2222-4222-8222-222222222222';

class FixtureAccess extends AccessControl {
  int revision = 3, approvals = 0;
  bool bound = false;
  IssuedAccess get entry => IssuedAccess(
    email: target,
    issuedAt: DateTime.utc(2026, 1, 1),
    expiresAt: DateTime.utc(2027, 1, 1),
    license: 'fixture-only',
    approved: true,
    objectId: bound ? objectId : null,
  );
  @override
  Future<String?> localPublicKey(MicrosoftUser admin) async =>
      AccessControl.trustedPublicKey;
  @override
  Future<({List<IssuedAccess> records, int consumed, int? revision})>
  issuedRegistryState(MicrosoftUser admin) async =>
      (records: [entry], consumed: 1, revision: revision);
  @override
  Future<List<IssuedAccess>> legacyIssuedLicenses(MicrosoftUser admin) async =>
      [];
  @override
  Future<IssuedAccess> approveResolvedAccount(
    MicrosoftUser admin,
    PilotDirectoryAccount account,
    int revision,
  ) async {
    expect(account.userPrincipalName, target);
    expect(account.objectId, objectId);
    expect(account.tenantId, admin.tenantId);
    expect(revision, this.revision);
    approvals++;
    bound = true;
    this.revision++;
    return entry;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled =
      AccessControl.directoryAdmissionEnabled &&
      AccessControl.adminObjectId == admin.id &&
      AccessControl.trustedPublicKey.isNotEmpty;
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  Future<void> open(
    WidgetTester tester,
    FixtureAccess access,
    Future<PilotDirectoryAccount> Function(String) lookup,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      JStudiosAdminPanel(
        admin: admin,
        access: access,
        directoryLookup: lookup,
        onClose: () {},
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'pending approval can be bound on phone without an invitation code',
    (tester) async {
      final access = FixtureAccess();
      var calls = 0;
      await open(tester, access, (email) async {
        calls++;
        expect(email, target);
        return const PilotDirectoryAccount(
          tenantId: MicrosoftAuthService.tenantId,
          objectId: objectId,
          userPrincipalName: target,
        );
      });
      final button = find.byTooltip('Konto zuordnen');
      await tester.scrollUntilVisible(
        button,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Kontozuordnung ausstehend'), findsOneWidget);
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button.hitTestable());
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(access.approvals, 1);
      expect(find.text('Dauerhaft freigegeben'), findsOneWidget);
      expect(find.byTooltip('Einladung anzeigen'), findsNothing);
      expect(find.text('Gültigkeitsdauer'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !enabled,
  );

  testWidgets(
    'directory not found preserves confirmed list and never writes approval',
    (tester) async {
      final access = FixtureAccess();
      await open(tester, access, (_) async {
        throw const PilotDirectoryException(PilotDirectoryFailure.notFound);
      });
      final button = find.byTooltip('Konto zuordnen');
      await tester.scrollUntilVisible(
        button,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button.hitTestable());
      await tester.pumpAndSettle();
      expect(access.approvals, 0);
      expect(access.bound, isFalse);
      expect(find.text('Kontozuordnung ausstehend'), findsOneWidget);
      expect(find.byTooltip('Konto zuordnen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !enabled,
  );
}
