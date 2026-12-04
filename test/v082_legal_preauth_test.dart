import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/legal_acceptance.dart';
import 'package:schul_manager_2/core/legal_release_bundle.dart';
import 'package:schul_manager_2/core/legal_strings.dart';
import 'package:schul_manager_2/core/login_strings.dart';
import 'package:schul_manager_2/features/onboarding/legal_acceptance_dialog.dart';
import 'package:schul_manager_2/main.dart';

import 'v082_legal_acceptance_test.dart' show bundle;

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  for (final language in LegalAcceptanceController.languages) {
    testWidgets(
      'standalone notice is readable without acceptance in $language',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final doc = bundle().privacy;
        final strings = LegalStrings(language);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => LegalDocumentReader.open(
                    context,
                    document: doc,
                    language: language,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text(doc.text), findsOneWidget);
        expect(find.text(strings(LegalMessage.privacy)), findsOneWidget);
        expect(find.textContaining(doc.version), findsOneWidget);
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(find.byKey(const ValueKey('legal-accept')), findsNothing);
        await tester.tap(find.text(strings(LegalMessage.close)));
        await tester.pumpAndSettle();
        expect(find.text(doc.text), findsNothing);
      },
    );
  }
  testWidgets('unconfigured legal build fails closed before workspace', (
    tester,
  ) async {
    if (!LegalReleaseBundle.enabled) {
      await expectLater(LegalReleaseBundle.load(), throwsStateError);
      return;
    }
    // This test must never contain a real approved legal asset.
    expect(LegalReleaseBundle.pinnedSha256, isEmpty);
    await LoginLanguagePreference().save('de');
    await tester.pumpWidget(const JStudiosAccessGate());
    await tester.pumpAndSettle();
    expect(
      find.text(const LegalStrings('de')(LegalMessage.unavailable)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('preauth-privacy')), findsOneWidget);
    expect(
      find.text(const LoginStrings('de')(LoginMessage.privacy)),
      findsOneWidget,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('preauth-privacy')));
    await tester.tap(find.byKey(const ValueKey('preauth-privacy')));
    await tester.pumpAndSettle();
    expect(find.byType(LegalAcceptanceDialog), findsNothing);
    expect(
      find.text(const LegalStrings('de')(LegalMessage.unavailable)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
