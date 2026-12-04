// The printing dependency still uses legacy Material types. These references
// deliberately exercise Flutter's temporary compatibility boundary.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart' as legacy;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('legacy PDF subtree receives active color scheme and locale', (
    tester,
  ) async {
    const color = Color(0xFF427A92);
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: color,
        brightness: Brightness.dark,
      ),
    );
    Color? legacyPrimary;
    String? cancelLabel;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: const Locale('de'),
        supportedLocales: const [Locale('de'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: MaterialUiCompatibilityBridge(
            child: Builder(
              builder: (context) {
                legacyPrimary = legacy.Theme.of(context).colorScheme.primary;
                cancelLabel = legacy.MaterialLocalizations.of(context)
                    .cancelButtonLabel;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(legacyPrimary, theme.colorScheme.primary);
    expect(cancelLabel?.toLowerCase(), 'abbrechen');
  });
}
