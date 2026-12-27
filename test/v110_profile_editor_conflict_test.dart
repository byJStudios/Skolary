import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/domain/sync/profile_document.dart';
import 'package:schul_manager_2/features/profile/profile_conflict_dialog.dart';
import 'package:schul_manager_2/features/profile/profile_editor.dart';

ProfileDocument doc(String name, String bio) => ProfileDocument(
  account: 'a' * 64,
  profile: LocalUserProfile(displayName: name, biography: bio),
);
void main() {
  testWidgets(
    'conflicts compare both values and require choices for each field',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Set<ProfileField>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  result = await showDialog<Set<ProfileField>>(
                    context: ctx,
                    builder: (_) => ProfileConflictDialog(
                      local: doc('Local name', 'Local bio'),
                      remote: doc('Cloud name', 'Cloud bio'),
                      fields: const {ProfileField.name, ProfileField.biography},
                      language: 'en',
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
      expect(find.text('Local name'), findsOneWidget);
      expect(find.text('Cloud name'), findsOneWidget);
      final save = find.byKey(const ValueKey('profile-conflict-save'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(
        find.byKey(const ValueKey('profile-conflict-name-true')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(
        find.byKey(const ValueKey('profile-conflict-biography-false')),
      );
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(result, {ProfileField.name});
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('failed durable save retains the form and allows retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var attempts = 0;
    ProfileEditResult? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                await showDialog<ProfileEditResult>(
                  context: ctx,
                  builder: (_) => JStudiosProfileEditor(
                    profile: const LocalUserProfile(displayName: 'Original'),
                    initialPhoto: null,
                    language: 'en',
                    cloudProfile: true,
                    onSave: (draft) async {
                      attempts++;
                      if (attempts == 1) throw StateError('synthetic quota');
                      saved = draft;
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
    await tester.enterText(find.byType(TextField).first, 'Edited');
    await tester.enterText(find.byType(TextField).last, 'Biography');
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Edited'), findsOneWidget);
    expect(find.byType(JStudiosProfileEditor), findsOneWidget);
    expect(find.text('synthetic quota'), findsNothing);
    expect(saved, isNull);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved!.profile.displayName, 'Edited');
    expect(saved!.profile.biography, 'Biography');
    expect(find.byType(JStudiosProfileEditor), findsNothing);
  });
}
