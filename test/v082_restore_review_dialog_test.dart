import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/settings/restore_review_dialog.dart';

void main() {
  testWidgets('nonempty workspace offers explicit recovery choices', (
    tester,
  ) async {
    RestoreReviewAction? action;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                action = await showDialog<RestoreReviewAction>(
                  context: context,
                  builder: (_) => RestoreReviewDialog(
                    language: 'de',
                    createdAt: DateTime.utc(2026, 11, 26),
                    currentRows: 6,
                    incomingRows: 11,
                    requiresRescue: true,
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Jetzt wiederherstellen'), findsNothing);
    expect(find.text('Vorhandene Rückfallsicherung wählen'), findsOneWidget);
    await tester.tap(find.text('Rückfallsicherung erstellen'));
    await tester.pumpAndSettle();
    expect(action, RestoreReviewAction.createRecovery);
  });

  testWidgets('empty workspace has direct restore action', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: RestoreReviewDialog(
          language: 'de',
          createdAt: DateTime.utc(2026, 11, 26),
          currentRows: 0,
          incomingRows: 11,
          requiresRescue: false,
        ),
      ),
    );
    expect(find.text('Jetzt wiederherstellen'), findsOneWidget);
    expect(find.text('Rückfallsicherung erstellen'), findsNothing);
  });

  testWidgets(
    'download request is required before selecting saved recovery file',
    (tester) async {
      var downloads = 0;
      var selects = 0;
      Uint8List? selected;
      final bytes = Uint8List.fromList([1, 2, 3]);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await showDialog<Uint8List>(
                    context: context,
                    builder: (_) => RecoveryDownloadDialog(
                      language: 'de',
                      fileName: 'Skolary_Recovery_Test.skolarybackup',
                      download: () async {
                        downloads++;
                      },
                      select: () async {
                        selects++;
                        return bytes;
                      },
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final select = find.widgetWithText(
        FilledButton,
        'Gespeicherte Datei prüfen & wiederherstellen',
      );
      expect(tester.widget<FilledButton>(select).onPressed, isNull);
      await tester.tap(find.text('Rückfallsicherung herunterladen'));
      await tester.pumpAndSettle();
      expect(downloads, 1);
      expect(tester.widget<FilledButton>(select).onPressed, isNotNull);
      await tester.tap(select);
      await tester.pumpAndSettle();
      expect(selects, 1);
      expect(selected, same(bytes));
    },
  );
}
