import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/excuse_strings.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/features/excuses/excuses.dart';
import 'package:schul_manager_2/features/excuses/signatures.dart';
import 'package:schul_manager_2/features/excuses/signature_templates.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const user = MicrosoftUser(
  id: 'fixture-user',
  tenantId: 'fixture-tenant',
  email: 'fixture@example.invalid',
  displayName: 'Fixture',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });
  test('all excuse translations and dynamic placeholders are complete', () {
    for (final language in AppSettingsController.languages) {
      final strings = ExcuseStrings(language);
      for (final message in ExcuseMessage.values) {
        expect(strings(message).trim(), isNotEmpty);
        expect(strings(message), isNot(contains('\uFFFD')));
        final formatted = strings.format(message, {
          'from': 'START',
          'to': 'END',
          'date': 'DATE',
          'count': '13',
          'total': '17',
          'error': 'DETAIL',
          'label': 'TEMPLATE',
        });
        expect(formatted, isNot(contains(RegExp(r'\{[a-z]+\}'))));
      }
      expect(
        strings.format(ExcuseMessage.confirmSignatureBody, {
          'label': 'TEMPLATE',
        }),
        contains('TEMPLATE'),
      );
      expect(
        strings.format(ExcuseMessage.deleteWarning, {'label': 'TEMPLATE'}),
        contains('TEMPLATE'),
      );
    }
    expect(
      AppSettingsController.languages
          .map((language) => ExcuseStrings(language)(ExcuseMessage.title))
          .toSet()
          .length,
      7,
    );
  });
  testWidgets('issued date defaults to today and is independently editable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final settings = AppSettingsController(storageScope: 'issued-date-fixture');
    await settings.load();
    await settings.setLanguage('de');
    await settings.setExcuseIdentity({
      'name': 'Test',
      'dob': '01.01.2010',
      'class': 'A',
      'teachers': 'T',
      'adult': 'false',
    });
    addTearDown(settings.dispose);
    final today = DateTime.now();
    String format(DateTime date) =>
        '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';
    final selected = DateTime(today.year, today.month, today.day == 1 ? 2 : 1);
    Widget page() => MaterialApp(
      home: Scaffold(
        body: JStudiosV074Excuses(settings: settings, user: user),
      ),
    );
    final dateButton = find.byKey(const ValueKey('excuse-issued-date'));
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('Erstellungsdatum: ${format(today)}'), findsOneWidget);
    expect(find.text('Fehlzeitraum auswählen'), findsOneWidget);
    await tester.ensureVisible(dateButton);
    await tester.tap(dateButton);
    await tester.pumpAndSettle();
    final dialog = find.byType(DatePickerDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('${selected.day}')).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: dialog, matching: find.text('OK')));
    await tester.pumpAndSettle();
    expect(find.text('Erstellungsdatum: ${format(selected)}'), findsOneWidget);
    expect(find.text('Fehlzeitraum auswählen'), findsOneWidget);
    await tester.tap(dateButton);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Erstellungsdatum: ${format(selected)}'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('Erstellungsdatum: ${format(today)}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'wide excuse fields are paired without losing form data on resize',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final settings = AppSettingsController(
        storageScope: 'wide-excuse-fixture',
      );
      await settings.load();
      await settings.setLanguage('de');
      await settings.setExcuseIdentity({
        'name': 'Test',
        'dob': '01.01.2010',
        'class': 'A',
        'teachers': 'T',
        'adult': 'false',
      });
      addTearDown(settings.dispose);
      final strings = ExcuseStrings('de');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV074Excuses(settings: settings, user: user),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final name = find.widgetWithText(
        TextFormField,
        strings(ExcuseMessage.name),
      );
      final hours = find.widgetWithText(
        TextFormField,
        strings(ExcuseMessage.hours),
      );
      expect(name, findsNothing);
      expect(hours, findsOneWidget);
      expect(
        tester.getRect(hours).right,
        lessThan(
          tester.getRect(find.text(strings(ExcuseMessage.signature))).left,
        ),
      );
      await tester.enterText(hours, '12');
      await tester.pump();
      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(find.text('12'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'personal section can collapse and reopen repeatedly on Windows',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final settings = AppSettingsController(
        storageScope: 'excuse-reopen-fixture',
      );
      await settings.load();
      await settings.setLanguage('de');
      addTearDown(settings.dispose);
      final strings = ExcuseStrings('de');
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: show,
              builder: (context, visible, _) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 210),
                child: visible
                    ? JStudiosV074Excuses(
                        key: const ValueKey('excuses'),
                        settings: settings,
                        user: user,
                      )
                    : const Center(
                        key: ValueKey('other'),
                        child: Text('Other module'),
                      ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final name = find.widgetWithText(
        TextFormField,
        strings(ExcuseMessage.name),
      );
      final title = find.text(strings(ExcuseMessage.personal));
      final tile = tester.widget<ExpansionTile>(
        find.byKey(const ValueKey('excuse-personal-section')),
      );
      expect(tile.shape, const Border());
      expect(tile.collapsedShape, const Border());
      expect(
        find.ancestor(of: title, matching: find.byType(Card)),
        findsOneWidget,
      );
      await tester.enterText(name, 'Fixture name');
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(name, findsOneWidget);
        expect(find.text('Fixture name'), findsWidgets);
      }
      for (final (field, value) in [
        (ExcuseMessage.birthDate, '01.01.2010'),
        (ExcuseMessage.schoolClass, 'A'),
        (ExcuseMessage.teachers, 'T'),
      ]) {
        await tester.enterText(
          find.widgetWithText(TextFormField, strings(field)),
          value,
        );
      }
      final save = find.text(strings(ExcuseMessage.identitySave));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(settings.excuseIdentity['name'], 'Fixture name');
      expect(title, findsNothing);
      expect(find.text(strings(ExcuseMessage.signature)), findsOneWidget);
      show.value = false;
      await tester.pumpAndSettle();
      expect(find.text('Other module'), findsOneWidget);
      expect(tester.takeException(), isNull);
      show.value = true;
      await tester.pumpAndSettle();
      expect(name, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: JStudiosV074Excuses(
                settings: settings,
                user: user,
                identityOnly: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(find.text('Fixture name'), findsWidgets);
      expect(find.text(strings(ExcuseMessage.signature)), findsNothing);
      await tester.enterText(name, 'Updated');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(settings.excuseIdentity['name'], 'Updated');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final language in AppSettingsController.languages) {
    testWidgets('prefilled excuse UI and German PDF notice in $language', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final settings = AppSettingsController(storageScope: 'excuse-$language');
      await settings.load();
      await settings.setLanguage(language);
      await settings.setExcuseIdentity({
        'name': 'Test',
        'dob': '01.01.2010',
        'class': 'A',
        'teachers': 'T',
        'adult': 'false',
      });
      addTearDown(settings.dispose);
      final strings = ExcuseStrings(language);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JStudiosV074Excuses(
              settings: settings,
              user: user,
              prefill: JStudiosV074ExcusePrefill(
                day: DateTime(2026, 11, 28),
                fromMinute: 480,
                toMinute: 540,
                netMinutes: 45,
                note: 'Fixture note',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(strings(ExcuseMessage.title)), findsOneWidget);
      expect(find.text(strings(ExcuseMessage.prefill)), findsOneWidget);
      expect(find.text(strings(ExcuseMessage.prefillHint)), findsOneWidget);
      expect(
        find.textContaining(
          strings.format(ExcuseMessage.minutesCount, {'count': '45'}),
        ),
        findsOneWidget,
      );
      final notice = find.text(strings(ExcuseMessage.documentLanguage));
      await tester.scrollUntilVisible(
        notice,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
      expect(find.text(strings(ExcuseMessage.send)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
    testWidgets('signature registration consent and cancel in $language', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final strings = ExcuseStrings(language);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: JStudiosSignatureSettings(user: user, language: language),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final register = find.text(strings(ExcuseMessage.register));
      expect(register, findsOneWidget);
      await tester.tap(register);
      await tester.pumpAndSettle();
      expect(find.text(strings(ExcuseMessage.registerTitle)), findsOneWidget);
      expect(
        find.text(
          strings(
            SignatureTemplates.automatic
                ? ExcuseMessage.signatureV3RegisterWarning
                : ExcuseMessage.registerWarning,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(strings(ExcuseMessage.cancel)));
      await tester.pumpAndSettle();
      expect(find.text(signatureSummary(0, language)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
