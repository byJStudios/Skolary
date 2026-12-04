import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/features/settings/private_web_backup_panel.dart';

void main() {
  testWidgets(
    'native backup is explicit export and verification, not restore',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PrivateWebBackupPanel(
                user: MicrosoftUser(
                  id: 'fixture-user',
                  tenantId: 'fixture-tenant',
                  email: 'fixture@example.invalid',
                  displayName: 'Fixture',
                ),
                language: 'de',
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('school-portable-export-create')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('school-portable-export-save')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('private-web-backup-create')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('school-backup-verify')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('private-web-backup-restore')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('private-web-backup-download')),
        findsNothing,
      );
    },
  );
}
