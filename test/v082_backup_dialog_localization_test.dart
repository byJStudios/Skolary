import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/features/settings/private_web_backup_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/backup_strings.dart';
import 'package:schul_manager_2/features/settings/backup_password_dialog.dart';
import 'package:schul_manager_2/features/settings/restore_review_dialog.dart';

void main() {
  const languages = ['de', 'en', 'lb', 'pl', 'tr', 'ru', 'uk'];
  test('backup dialog translations and placeholders are complete', () {
    for (final language in languages) {
      final strings = BackupStrings(language);
      for (final message in BackupMessage.values) {
        expect(strings(message).trim(), isNotEmpty);
        expect(strings(message), isNot(contains('\uFFFD')));
      }
      expect(strings.validated('DATE', 'TIME'), contains('DATE'));
      expect(strings.validated('DATE', 'TIME'), contains('TIME'));
      final counts = strings.counts(12, 87);
      expect(counts, contains('12'));
      expect(counts, contains('87'));
      expect(counts, isNot(contains('{')));
    }
    expect(
      languages
          .map((l) => BackupStrings(l)(BackupMessage.restoreTitle))
          .toSet()
          .length,
      7,
    );
  });

  for (final language in languages) {
    testWidgets('portability warning and recovery download gate in $language', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final strings = BackupStrings(language);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PrivateWebBackupPanel(
                user: const MicrosoftUser(
                  id: 'fixture-user',
                  tenantId: 'fixture-tenant',
                  email: 'fixture@example.invalid',
                  displayName: 'Fixture',
                ),
                language: language,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(strings(BackupMessage.portabilityHint)), findsOneWidget);
      expect(find.text(strings(BackupMessage.encryptedHint)), findsOneWidget);
      expect(
        find.byKey(const ValueKey('private-web-backup-restore')),
        findsNothing,
      );
      final export = find.byKey(
        const ValueKey('school-portable-export-create'),
      );
      await tester.ensureVisible(export);
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(find.text(strings(BackupMessage.portableWarning)), findsOneWidget);
      await tester.tap(find.text(strings(BackupMessage.cancel)));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('school-portable-export-save')),
        findsNothing,
      );
      var downloads = 0;
      var selects = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: RecoveryDownloadDialog(
            language: language,
            fileName: 'fixture.skolarybackup',
            download: () async {
              downloads++;
            },
            select: () async {
              selects++;
              return Uint8List(0);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final verify = find.widgetWithText(
        FilledButton,
        strings(BackupMessage.verifyRestore),
      );
      expect(tester.widget<FilledButton>(verify).onPressed, isNull);
      final download = find.text(strings(BackupMessage.downloadRecovery));
      await tester.ensureVisible(download);
      await tester.tap(download);
      await tester.pumpAndSettle();
      expect(downloads, 1);
      expect(selects, 0);
      expect(tester.widget<FilledButton>(verify).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });
    testWidgets('password and restore safety controls render in $language', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final strings = BackupStrings(language);
      await tester.pumpWidget(
        MaterialApp(
          home: BackupPasswordDialog(
            title: strings(BackupMessage.setPassword),
            repeat: true,
            language: language,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final proceed = find.widgetWithText(
        FilledButton,
        strings(BackupMessage.proceed),
      );
      expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.first, '123456789012');
      await tester.enterText(fields.last, '123456789013');
      await tester.pump();
      expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
      await tester.enterText(fields.last, '123456789012');
      await tester.pump();
      expect(tester.widget<FilledButton>(proceed).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: RestoreReviewDialog(
            language: language,
            createdAt: DateTime.utc(2026, 11, 26),
            currentRows: 12,
            incomingRows: 87,
            requiresRescue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(strings(BackupMessage.replaceWarning)), findsOneWidget);
      expect(find.text(strings(BackupMessage.chooseRecovery)), findsOneWidget);
      expect(find.text(strings(BackupMessage.createRecovery)), findsOneWidget);
      expect(find.text(strings(BackupMessage.restoreNow)), findsNothing);
      expect(find.text(strings.counts(12, 87)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
