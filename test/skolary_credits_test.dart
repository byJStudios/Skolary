import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/shared/widgets/skolary_credits.dart';

void main() {
  testWidgets(
    'credits preserve wording and use a font-independent heart icon',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SkolaryCredits(style: TextStyle(fontSize: 12))),
        ),
      );
      final icon = tester.widget<Icon>(find.byIcon(Icons.favorite));
      expect(icon.size, 12);
      expect(icon.semanticLabel, 'heart');
      final text = tester.widget<Text>(
        find.descendant(
          of: find.byType(SkolaryCredits),
          matching: find.byType(Text),
        ),
      );
      expect(
        text.textSpan!.toPlainText(includePlaceholders: false),
        'Made with  by Julian Schmitz from JStudios',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
