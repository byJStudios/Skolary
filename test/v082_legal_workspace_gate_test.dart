import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/legal_acceptance.dart';
import 'package:schul_manager_2/core/legal_release_bundle.dart';
import 'package:schul_manager_2/core/legal_workspace_gate.dart';

import 'v082_legal_acceptance_test.dart' show bundle, FixtureStore;

void main() {
  final scope = 'a' * 64;
  late LegalDocumentBundle docs;
  late FixtureStore store;
  late bool active;
  late List<String> events;
  late LegalWorkspaceGate gate;
  LegalAcceptanceIntent intent() => LegalAcceptanceIntent(
    bundleFingerprint: docs.fingerprint,
    uiLanguage: 'de',
    termsAccepted: true,
    privacyAcknowledged: true,
  );
  Future<LegalEntryOutcome> attempt({
    Future<LegalAcceptanceIntent?> Function(LegalDocumentBundle, String)?
    prompt,
    String? account,
  }) async {
    final result = await gate.authorize(
      scope: account ?? scope,
      language: 'de',
      sessionActive: () => active,
      prompt: (b, l) async {
        events.add('prompt');
        expect(b.fingerprint, docs.fingerprint);
        return prompt == null ? intent() : await prompt(b, l);
      },
    );
    // Mock workspace opening only after the actual gate result.
    if (result == LegalEntryOutcome.accepted && active) events.add('workspace');
    return result;
  }

  setUp(() {
    docs = bundle();
    store = FixtureStore();
    active = true;
    events = [];
    gate = LegalWorkspaceGate(
      loadBundle: () async {
        events.add('bundle');
        return docs;
      },
      openStore: (_) async {
        events.add('store');
        return store;
      },
      closeStore: (_) async {
        events.add('close');
      },
      now: () => DateTime.utc(2026, 11, 28),
    );
  });

  test('first entry requires explicit intent before workspace', () async {
    expect(await attempt(), LegalEntryOutcome.accepted);
    expect(events, ['bundle', 'store', 'prompt', 'close', 'workspace']);
    expect(store.writes, 1);
    events.clear();
    expect(await attempt(), LegalEntryOutcome.accepted);
    expect(events, ['bundle', 'store', 'close', 'workspace']);
    expect(store.writes, 1);
  });
  test('decline never writes or enters workspace', () async {
    expect(
      await attempt(prompt: (_, _) async => null),
      LegalEntryOutcome.declined,
    );
    expect(events, ['bundle', 'store', 'prompt', 'close']);
    expect(store.writes, 0);
  });
  test('wrong language or stale intent stays blocked', () async {
    expect(
      await attempt(
        prompt: (_, _) async => LegalAcceptanceIntent(
          bundleFingerprint: docs.fingerprint,
          uiLanguage: 'en',
          termsAccepted: true,
          privacyAcknowledged: true,
        ),
      ),
      LegalEntryOutcome.unavailable,
    );
    expect(
      await attempt(
        prompt: (_, _) async => const LegalAcceptanceIntent(
          bundleFingerprint: 'wrong',
          uiLanguage: 'de',
          termsAccepted: true,
          privacyAcknowledged: true,
        ),
      ),
      LegalEntryOutcome.unavailable,
    );
    expect(store.writes, 0);
    expect(events, isNot(contains('workspace')));
  });
  test('new account and changed terms require a new prompt', () async {
    await attempt();
    events.clear();
    expect(
      await attempt(account: 'b' * 64, prompt: (_, _) async => null),
      LegalEntryOutcome.declined,
    );
    expect(events, contains('prompt'));
    docs = bundle(version: 'fixture-2');
    events.clear();
    expect(
      await attempt(prompt: (_, _) async => null),
      LegalEntryOutcome.declined,
    );
    expect(events, contains('prompt'));
    expect(store.writes, 1);
  });
  test('read failure does not offer a write', () async {
    store.failRead = true;
    expect(await attempt(), LegalEntryOutcome.unavailable);
    expect(events, ['bundle', 'store', 'close']);
    expect(store.writes, 0);
  });
  test('unconfirmed write remains blocked', () async {
    store.loseWrite = true;
    expect(await attempt(), LegalEntryOutcome.unavailable);
    expect(events, ['bundle', 'store', 'prompt', 'close']);
  });
  test('revocation while prompt open cannot accept', () async {
    expect(
      await attempt(
        prompt: (_, _) async {
          active = false;
          return intent();
        },
      ),
      LegalEntryOutcome.unavailable,
    );
    expect(store.writes, 0);
    expect(events, isNot(contains('workspace')));
  });
  test('concurrent attempt does not open a second store', () async {
    final entered = Completer<void>(), release = Completer<void>();
    final first = attempt(
      prompt: (_, _) async {
        entered.complete();
        await release.future;
        return intent();
      },
    );
    await entered.future;
    expect(await attempt(), LegalEntryOutcome.unavailable);
    release.complete();
    expect(await first, LegalEntryOutcome.accepted);
    expect(events.where((e) => e == 'store').length, 1);
  });
  test('missing release bundle never opens account store', () async {
    gate = LegalWorkspaceGate(
      loadBundle: () async => throw StateError('missing'),
      openStore: (_) async {
        fail('store must not open');
      },
      closeStore: (_) async {},
      now: DateTime.now,
    );
    expect(await attempt(), LegalEntryOutcome.unavailable);
    expect(events, isEmpty);
  });
  test('close error cannot report successful entry', () async {
    gate = LegalWorkspaceGate(
      loadBundle: () async => docs,
      openStore: (_) async => store,
      closeStore: (_) async => throw StateError('close failed'),
      now: DateTime.now,
    );
    expect(await attempt(), LegalEntryOutcome.unavailable);
    expect(events, isNot(contains('workspace')));
  });

  Map<String, Object> manifest() => {
    'schema': 1,
    for (final d in [docs.terms, docs.privacy])
      d.kind.name: {
        'version': d.version,
        'language': d.language,
        'text': d.text,
        'sha256': d.digest,
      },
  };
  LegalDocumentBundle parse(Map<String, Object> value) {
    final bytes = utf8.encode(jsonEncode(value));
    return LegalReleaseBundle.parse(bytes, sha256.convert(bytes).toString());
  }

  test('manifest requires exact pinned bytes and exact document hashes', () {
    final value = manifest();
    expect(parse(value).fingerprint, docs.fingerprint);
    final bytes = utf8.encode(jsonEncode(value));
    expect(() => LegalReleaseBundle.parse(bytes, 'a' * 64), throwsStateError);
    expect(() => LegalReleaseBundle.parse(bytes, ''), throwsStateError);
    final terms = value['terms']! as Map<String, Object>;
    terms['text'] = 'changed text';
    expect(() => parse(value), throwsStateError);
  });
  test('manifest rejects incomplete or unknown schema', () {
    expect(() => parse({'schema': 1}), throwsFormatException);
    final value = manifest()..['schema'] = 2;
    expect(() => parse(value), throwsFormatException);
    final extra = manifest()..['extra'] = 'bad';
    expect(() => parse(extra), throwsFormatException);
  });
}
