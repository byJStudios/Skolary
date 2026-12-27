import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/legal_acceptance.dart';
import 'package:schul_manager_2/core/legal_strings.dart';
import 'package:schul_manager_2/features/onboarding/legal_acceptance_dialog.dart';

LegalDocumentBundle bundle({
  String terms = 'Synthetic terms.',
  String version = 'fixture-1',
  String privacy = 'Synthetic privacy.',
}) => LegalDocumentBundle(
  terms: LegalDocument(
    kind: LegalDocumentKind.terms,
    version: version,
    language: 'de',
    text: terms,
  ),
  privacy: LegalDocument(
    kind: LegalDocumentKind.privacy,
    version: 'fixture-1',
    language: 'de',
    text: privacy,
  ),
);

class FixtureStore implements LegalReceiptStore {
  final values = <(String, String), String>{};
  int writes = 0;
  bool loseWrite = false, failRead = false;
  Future<void> Function()? afterWrite;

  @override
  Future<String?> read(String scope, String fingerprint) async {
    if (failRead) throw StateError('read failed');
    return values[(scope, fingerprint)];
  }

  @override
  Future<bool> writeIfUnchanged(
    String scope,
    String fingerprint,
    String? expectedRaw,
    String raw,
  ) async {
    if (values[(scope, fingerprint)] != expectedRaw) return false;
    writes++;
    if (!loseWrite) values[(scope, fingerprint)] = raw;
    await afterWrite?.call();
    return true;
  }
}

void main() {
  final scope = 'a' * 64;
  final other = 'b' * 64;
  final date = DateTime.utc(2026, 11, 28, 12);
  late FixtureStore store;
  late LegalDocumentBundle docs;
  late bool active;
  LegalAcceptanceController controller({
    LegalDocumentBundle? documents,
    String? account,
  }) => LegalAcceptanceController(
    scope: account ?? scope,
    bundle: documents ?? docs,
    store: store,
    sessionActive: () => active,
    now: () => date,
  );
  LegalAcceptanceIntent intent({
    bool terms = true,
    bool privacy = true,
    String? fingerprint,
    String language = 'de',
  }) => LegalAcceptanceIntent(
    bundleFingerprint: fingerprint ?? docs.fingerprint,
    uiLanguage: language,
    termsAccepted: terms,
    privacyAcknowledged: privacy,
  );
  setUp(() {
    store = FixtureStore();
    docs = bundle();
    active = true;
  });

  test('both explicit declarations are required; missing receipt is not acceptance', () async {
    final c = controller();
    expect(await c.inspect(), LegalAcceptanceState.required);
    expect(await c.accept(intent(terms: false)), LegalAcceptanceState.required);
    expect(
      await c.accept(intent(privacy: false)),
      LegalAcceptanceState.required,
    );
    expect(
      await c.accept(intent(fingerprint: 'stale')),
      LegalAcceptanceState.required,
    );
    expect(
      await c.accept(intent(language: 'nl')),
      LegalAcceptanceState.required,
    );
    expect(store.writes, 0);
  });
  test('read-back confirms exact version, text, account and language; no duplicate write', () async {
    final c = controller();
    expect(
      await c.accept(intent(language: 'tr')),
      LegalAcceptanceState.accepted,
    );
    expect(await c.inspect(), LegalAcceptanceState.accepted);
    expect(await controller().inspect(), LegalAcceptanceState.accepted);
    expect(await c.accept(intent()), LegalAcceptanceState.accepted);
    expect(store.writes, 1);
    final raw = jsonDecode(store.values.values.single) as Map<String, dynamic>;
    expect(raw['scope'], scope);
    expect(raw['terms'], docs.terms.identity);
    expect(raw['privacy'], docs.privacy.identity);
    expect(raw['uiLanguage'], 'tr');
    expect(raw['acceptedAtUtc'], date.toIso8601String());
    expect(raw.containsKey('gdprConsent'), isFalse);
  });
  test(
    'another account, changed bytes or changed version require new acceptance',
    () async {
      await controller().accept(intent());
      expect(
        await controller(account: other).inspect(),
        LegalAcceptanceState.required,
      );
      expect(
        await controller(documents: bundle(terms: 'Synthetic terms changed.'))
            .inspect(),
        LegalAcceptanceState.required,
      );
      expect(
        await controller(documents: bundle(version: 'fixture-2')).inspect(),
        LegalAcceptanceState.required,
      );
      expect(
        await controller(
          documents: bundle(privacy: 'Synthetic privacy changed.'),
        ).inspect(),
        LegalAcceptanceState.required,
      );
      final changed = bundle(version: 'fixture-2');
      expect(
        await controller(documents: changed)
            .accept(intent(fingerprint: changed.fingerprint)),
        LegalAcceptanceState.accepted,
      );
      expect(store.values.length, 2);
    },
  );
  for (final field in [
    'scope',
    'terms',
    'privacy',
    'termsAccepted',
    'privacyAcknowledged',
    'acceptedAtUtc',
    'schema',
    'action',
    'uiLanguage',
  ]) {
    test('corrupt receipt fails closed: $field', () async {
      final c = controller();
      await c.accept(intent());
      final k = (scope, docs.fingerprint);
      final raw = jsonDecode(store.values[k]!) as Map<String, dynamic>;
      raw[field] = 'invalid';
      store.values[k] = jsonEncode(raw);
      expect(await c.inspect(), LegalAcceptanceState.required);
    });
  }
  test('read error and unconfirmed write never report acceptance', () async {
    final c = controller();
    store.failRead = true;
    expect(await c.inspect(), LegalAcceptanceState.unavailable);
    expect(await c.accept(intent()), LegalAcceptanceState.unavailable);
    expect(store.writes, 0);
    store.failRead = false;
    store.loseWrite = true;
    expect(await c.accept(intent()), LegalAcceptanceState.unavailable);
    expect(await c.inspect(), LegalAcceptanceState.required);
  });
  test('revocation during write remains blocked, even if lease later appears active', () async {
    final c = controller();
    store.afterWrite = () async {
      active = false;
    };
    expect(await c.accept(intent()), LegalAcceptanceState.unavailable);
    active = true;
    expect(await c.inspect(), LegalAcceptanceState.unavailable);
    expect(
      await controller(account: other).inspect(),
      LegalAcceptanceState.required,
    );
  });
  test('concurrent operations do not dispatch a second write', () async {
    final c = controller();
    final started = Completer<void>(), release = Completer<void>();
    store.afterWrite = () async {
      started.complete();
      await release.future;
    };
    final pending = c.accept(intent());
    await started.future;
    expect(await c.inspect(), LegalAcceptanceState.unavailable);
    expect(await c.accept(intent()), LegalAcceptanceState.unavailable);
    release.complete();
    expect(await pending, LegalAcceptanceState.accepted);
    expect(store.writes, 1);
  });
  test('invalid document and account roles rejected', () {
    expect(
      () => LegalDocument(
        kind: LegalDocumentKind.terms,
        version: '',
        language: 'de',
        text: 'fixture',
      ),
      throwsArgumentError,
    );
    expect(
      () => LegalDocumentBundle(terms: docs.privacy, privacy: docs.terms),
      throwsArgumentError,
    );
    expect(() => controller(account: 'raw-email'), throwsArgumentError);
  });
  test('German owner wording exact and all strings present', () {
    expect(
      const LegalStrings('de')(LegalMessage.acceptTerms),
      'Ich akzeptiere die Nutzungsbedingungen von Skolary (bei Minderjährigen mit Einwilligung der Erziehungsberechtigten).',
    );
    for (final l in LegalAcceptanceController.languages) {
      for (final key in LegalMessage.values) {
        expect(LegalStrings(l)(key).trim(), isNotEmpty);
        expect(LegalStrings(l)(key), isNot(contains('\uFFFD')));
      }
    }
  });
  for (final fullscreen in [false, true]) {
    for (final l in LegalAcceptanceController.languages) {
      testWidgets(
        'explicit legal dialog and cancel in $l fullscreen=$fullscreen',
        (tester) async {
          tester.view.physicalSize = const Size(375, 812);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          LegalAcceptanceIntent? result;
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      result = await LegalAcceptanceDialog.open(
                        context,
                        bundle: docs,
                        language: l,
                        fullscreen: fullscreen,
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          );
          final accept = find.byKey(const ValueKey('legal-accept'));
          final terms = find.byKey(const ValueKey('legal-terms'));
          final privacy = find.byKey(const ValueKey('legal-privacy'));
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(
            find.byType(AlertDialog),
            fullscreen ? findsNothing : findsOneWidget,
          );
          expect(tester.widget<FilledButton>(accept).onPressed, isNull);
          expect(terms, findsNothing);
          expect(privacy, findsNothing);
          await tester.ensureVisible(
            find.byKey(const ValueKey('legal-decline')),
          );
          await tester.tap(find.byKey(const ValueKey('legal-decline')));
          await tester.pumpAndSettle();
          expect(result, isNull);
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.byKey(const ValueKey('legal-open-terms')),
          );
          await tester.tap(find.byKey(const ValueKey('legal-open-terms')));
          await tester.pumpAndSettle();
          expect(find.text(docs.terms.text), findsOneWidget);
          expect(tester.widget<Checkbox>(terms).value, isFalse);
          expect(
            tester
                .getCenter(find.byKey(const ValueKey('legal-ready-viewport')))
                .dy,
            closeTo(tester.getCenter(terms).dy, .5),
          );
          expect(tester.widget<Checkbox>(terms).onChanged, isNotNull);
          await tester.tap(find.byKey(const ValueKey('legal-document-cancel')));
          await tester.pumpAndSettle();
          expect(tester.widget<FilledButton>(accept).onPressed, isNull);
          await tester.tap(find.byKey(const ValueKey('legal-open-terms')));
          await tester.pumpAndSettle();
          await tester.ensureVisible(terms);
          await tester.tap(terms);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('legal-document-confirm')),
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<Icon>(find.byKey(const ValueKey('legal-terms-status')))
                .icon,
            Icons.check_circle_outline,
          );
          expect(tester.widget<FilledButton>(accept).onPressed, isNull);
          await tester.ensureVisible(
            find.byKey(const ValueKey('legal-open-privacy')),
          );
          await tester.tap(find.byKey(const ValueKey('legal-open-privacy')));
          await tester.pumpAndSettle();
          expect(find.text(docs.privacy.text), findsOneWidget);
          expect(tester.widget<Checkbox>(privacy).value, isFalse);
          expect(
            tester
                .getCenter(find.byKey(const ValueKey('legal-ready-viewport')))
                .dy,
            closeTo(tester.getCenter(privacy).dy, .5),
          );
          await tester.ensureVisible(privacy);
          await tester.tap(privacy);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('legal-document-confirm')),
          );
          await tester.pumpAndSettle();
          expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);
          await tester.ensureVisible(accept);
          await tester.tap(accept);
          await tester.pumpAndSettle();
          expect(result?.termsAccepted, isTrue);
          expect(result?.privacyAcknowledged, isTrue);
          expect(result?.bundleFingerprint, docs.fingerprint);
          expect(result?.uiLanguage, l);
          expect(store.writes, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'long document requires scroll to end and explicit confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final longDocs = bundle(
        terms: List.filled(180, 'Synthetic legal terms paragraph.').join('\n'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LegalAcceptanceDialog(
            bundle: longDocs,
            language: 'de',
            fullscreen: true,
          ),
        ),
      );
      final openTerms = find.byKey(const ValueKey('legal-open-terms'));
      final accept = find.byKey(const ValueKey('legal-accept'));
      final terms = find.byKey(const ValueKey('legal-terms'));
      await tester.ensureVisible(openTerms);
      await tester.tap(openTerms);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(terms).onChanged, isNull);
      final rect = tester.getRect(terms);
      expect(rect.bottom, lessThanOrEqualTo(812));
      final documentScroll = find.byKey(
        const ValueKey('legal-document-scroll'),
      );
      final confirmButton = find.byKey(
        const ValueKey('legal-document-confirm'),
      );
      final documentRect = tester.getRect(documentScroll);
      final buttonRect = tester.getRect(confirmButton);
      final dialogRect = tester.getRect(
        find.byKey(const ValueKey('legal-document-panel')),
      );
      expect(documentRect.height, greaterThan(dialogRect.height * .5));
      expect(dialogRect.bottom - buttonRect.bottom, lessThan(40));
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('legal-document-confirm')),
            )
            .onPressed,
        isNull,
      );
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('legal-document-scroll')),
          )
          .controller!;
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      scroll.jumpTo(scroll.position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(terms).onChanged, isNull);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(terms).onChanged, isNotNull);
      final readyLabel = find.byKey(const ValueKey('legal-ready-label'));
      expect(
        tester.getCenter(readyLabel).dy,
        closeTo(tester.getCenter(terms).dy, .5),
      );
      expect(tester.getRect(documentScroll), documentRect);
      expect(tester.getRect(confirmButton), buttonRect);
      await tester.ensureVisible(terms);
      await tester.tap(terms);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('legal-document-cancel')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Icon>(find.byKey(const ValueKey('legal-terms-status')))
            .icon,
        Icons.chevron_right,
      );
      expect(tester.widget<FilledButton>(accept).onPressed, isNull);
      await tester.tap(openTerms);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(terms).onChanged, isNull);
      final reopened = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('legal-document-scroll')),
          )
          .controller!;
      reopened.jumpTo(reopened.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(terms);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('legal-document-confirm')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Icon>(find.byKey(const ValueKey('legal-terms-status')))
            .icon,
        Icons.check_circle_outline,
      );
      expect(tester.widget<FilledButton>(accept).onPressed, isNull);
      await tester.tap(openTerms);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('legal-document-cancel')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Icon>(find.byKey(const ValueKey('legal-terms-status')))
            .icon,
        Icons.chevron_right,
      );
      expect(store.writes, 0);
      expect(tester.takeException(), isNull);
    },
  );
  for (final brightness in Brightness.values) {
    testWidgets('legal prompt and reader inherit saved theme $brightness', (
      tester,
    ) async {
      final theme = ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xffbb88ff),
          brightness: brightness,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => LegalAcceptanceDialog.open(
                  context,
                  bundle: bundle(),
                  language: 'en',
                  appearanceTheme: theme,
                ),
                child: const Text('Open legal prompt'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open legal prompt'));
      await tester.pumpAndSettle();
      final terms = find.byKey(const ValueKey('legal-open-terms'));
      expect(Theme.of(tester.element(terms)).colorScheme, theme.colorScheme);
      await tester.tap(terms);
      await tester.pumpAndSettle();
      final reader = find.byKey(const ValueKey('legal-document-panel'));
      expect(Theme.of(tester.element(reader)).colorScheme, theme.colorScheme);
      await tester.tap(find.byKey(const ValueKey('legal-document-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('legal-decline')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('optional analytics is the third legal item; no default grant', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LegalAcceptanceDialog(
            bundle: bundle(),
            language: 'de',
            analyticsChoiceAvailable: true,
            analyticsInitial: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final analytics = find.byKey(const ValueKey('legal-open-analytics'));
    final privacy = find.byKey(const ValueKey('legal-open-privacy'));
    expect(analytics, findsOneWidget);
    expect(
      tester.getTopLeft(analytics).dy,
      greaterThan(tester.getTopLeft(privacy).dy),
    );
    await tester.ensureVisible(analytics);
    await tester.tap(analytics);
    await tester.pumpAndSettle();
    expect(find.text('Deaktivieren'), findsOneWidget);
    await tester.tap(find.text('Deaktivieren'));
    await tester.pumpAndSettle();
    expect(find.text('Aus'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('legal-accept')))
          .onPressed,
      isNull,
    );
  });
  testWidgets(
    'existing granted account shows active without an analytics prompt',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LegalAcceptanceDialog(
              bundle: bundle(),
              language: 'de',
              analyticsChoiceAvailable: true,
              analyticsInitial: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Aktiv'), findsOneWidget);
      expect(find.text('Details zur Nutzungsstatistik'), findsNothing);
      final row = find.byKey(const ValueKey('legal-open-analytics'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Aktiv lassen'), findsOneWidget);
      expect(find.textContaining('Julian Schmitz (JStudios)'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('analytics-disclosure-details')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Julian Schmitz (JStudios)'), findsOneWidget);
    },
  );
}
