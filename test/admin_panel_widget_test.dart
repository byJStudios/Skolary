import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/admin_panel.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testAdminId = '11111111-1111-4111-8111-111111111111';

  final fixtureEnabled = AccessControl.adminObjectId == testAdminId;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('Admin-Panel oeffnet Wiederherstellungsdialog', (tester) async {
    const admin = MicrosoftUser(
      id: testAdminId,
      tenantId: MicrosoftAuthService.tenantId,
      email: 'administrator@example.invalid',
      displayName: 'Testadministrator',
    );

    await tester.pumpWidget(
      JStudiosAdminPanel(admin: admin, access: AccessControl(), onClose: () {}),
    );

    await tester.pumpAndSettle();

    expect(find.text('JStudios Admin Panel'), findsOneWidget);

    expect(find.text('Benutzerverwaltung'), findsOneWidget);

    final restore = find.text('Schlüssel wiederherstellen');

    await tester.scrollUntilVisible(
      restore,
      250,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.tap(restore);
    await tester.pumpAndSettle();

    expect(find.text('Admin-Schlüssel wiederherstellen'), findsOneWidget);

    expect(find.text('Importieren'), findsOneWidget);
  }, skip: !fixtureEnabled);
}
