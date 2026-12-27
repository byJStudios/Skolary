import 'package:schul_manager_2/shared/widgets/language_flag.dart';

import 'dart:typed_data';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/data/sync/profile_sync_service.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/domain/sync/dashboard_preferences.dart';
import 'package:schul_manager_2/domain/sync/profile_document.dart';
import 'package:schul_manager_2/features/profile/profile_editor.dart';

import 'signature_v3_graph_transport_test.dart' show GraphFixture, identity;

void main() {
  testWidgets('country editor immediately renders the chosen flag', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: JStudiosProfileEditor(
            field: ProfileField.country,
            profile: LocalUserProfile(
              displayName: 'Name',
              country: 'DE',
              biography: 'Bio',
            ),
            initialPhoto: null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final selected = find.byType(JStudiosFlag).hitTestable();
    expect(tester.widget<JStudiosFlag>(selected).code, 'DE');
    await tester.tap(selected);
    await tester.pumpAndSettle();
    final item = find.text('Frankreich').last;
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(tester.widget<JStudiosFlag>(selected).code, 'FR');
  });
  testWidgets('settings field editor saves only its selected field', (
    tester,
  ) async {
    const profile = LocalUserProfile(
      displayName: 'Name',
      country: 'DE',
      biography: 'Bio',
    );
    ProfileEditResult? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await showDialog<ProfileEditResult>(
                  context: context,
                  builder: (_) => const JStudiosProfileEditor(
                    field: ProfileField.biography,
                    profile: profile,
                    initialPhoto: null,
                  ),
                );
              },
              child: const Text('edit'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('edit'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Updated');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(saved!.profile.biography, 'Updated');
    expect(saved!.profile.displayName, 'Name');
    expect(saved!.profile.country, 'DE');
    expect(saved!.photoChanged, isFalse);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'dashboard uses the scoped AppFolder lease and rejects stale writes',
    () async {
      final fixture = GraphFixture(name: 'skolary-dashboard-v1.json');
      final profile = ProfileGraphTransport(
        identity: identity,
        client: fixture.client,
        tokenProvider: () async => 'synthetic-only',
        active: () => fixture.active,
        conditionalWritesVerified: true,
      );
      final dashboard = profile.dashboard();
      final account = ProfileDocument.accountFor(identity);
      const prefs = DashboardPreferences();
      final first = await dashboard.commit(null, prefs.encode(account));
      final next = await dashboard.commit(
        first,
        prefs.copy(hide: true).encode(account),
      );
      expect((await dashboard.read())!.raw, next.raw);
      fixture.competing = () {
        fixture.competing = null;
        fixture.raw = first.raw;
        fixture.version++;
      };
      await expectLater(
        dashboard.commit(next, prefs.copy(cards: ['actions']).encode(account)),
        throwsA(isA<ProfileConflict>()),
      );
      expect(fixture.raw, first.raw);
      await expectLater(
        dashboard.commit(first, prefs.encode('other')),
        throwsFormatException,
      );
      profile.close();
      await expectLater(dashboard.read(), throwsStateError);
    },
  );

  testWidgets(
    'Windows settings opens complete profile editor and preserves draft on resize',
    (tester) async {
      tester.view.physicalSize = const Size(1240, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const profile = LocalUserProfile(displayName: 'Synthetic', country: 'DE');
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final s = AppSettingsController()..language = 'en';
      addTearDown(s.dispose);
      final photo = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 256, height: 256)),
      );
      ProfileEditResult? saved;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: Builder(
              builder: (context) => SettingsPanel(
                settings: s,
                texts: AppStrings('en'),
                user: identity,
                profile: profile,
                profilePhoto: photo,
                onEditProfile: () async {
                  saved = await showDialog<ProfileEditResult>(
                    context: context,
                    builder: (_) => JStudiosProfileEditor(
                      profile: profile,
                      initialPhoto: photo,
                      language: 'en',
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-profile')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings-edit-full-profile')),
      );
      await tester.pumpAndSettle();
      final editor = find.byType(JStudiosProfileEditor);
      expect(editor, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: editor,
          matching: find.byIcon(Icons.delete_outline),
        ),
      );
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: editor,
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, 'New name');
      await tester.enterText(fields.last, 'Windows bio');
      tester.view.physicalSize = const Size(1920, 1080);
      await tester.pumpAndSettle();
      final country = find.descendant(
        of: editor,
        matching: find.byType(DropdownButtonFormField<String>),
      );
      expect(country, findsOneWidget);
      await tester.ensureVisible(country);
      await tester.tap(country);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Denmark').last);
      await tester.tap(find.text('Denmark').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saved!.profile.displayName, 'New name');
      expect(saved!.profile.biography, 'Windows bio');
      expect(saved!.profile.country, 'DK');
      expect(saved!.photoChanged, isTrue);
      expect(saved!.photo, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
