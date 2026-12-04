import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/legal_acceptance.dart';
import 'package:schul_manager_2/data/storage/sqlite_legal_receipt_store.dart';

import 'v082_legal_acceptance_test.dart' show bundle;

void main() {
  setUpAll(ffi.sqfliteFfiInit);
  final scope = 'a' * 64, other = 'b' * 64;
  late Directory dir;
  late SqliteLegalReceiptStore store;
  late String filename;
  late LegalDocumentBundle docs;
  Future<SqliteLegalReceiptStore> open(String account, String file) =>
      SqliteLegalReceiptStore.openFixture(
        factory: ffi.databaseFactoryFfi,
        scope: account,
        databasePath: file,
      );
  LegalAcceptanceController controller(
    SqliteLegalReceiptStore storage,
    LegalDocumentBundle documents,
  ) => LegalAcceptanceController(
    scope: scope,
    bundle: documents,
    store: storage,
    sessionActive: () => true,
    now: () => DateTime.utc(2026, 11, 28),
  );
  LegalAcceptanceIntent intent(LegalDocumentBundle documents) =>
      LegalAcceptanceIntent(
        bundleFingerprint: documents.fingerprint,
        uiLanguage: 'de',
        termsAccepted: true,
        privacyAcknowledged: true,
      );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('legal-receipt-fixture-');
    filename = '${dir.path}/skolary_legal_fixture_v1_$scope.sqlite';
    docs = bundle();
    store = await open(scope, filename);
  });
  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  test('explicit receipt persists through close and reopen; separate versions retained', () async {
    final c = controller(store, docs);
    expect(await c.inspect(), LegalAcceptanceState.required);
    expect(await c.accept(intent(docs)), LegalAcceptanceState.accepted);
    final raw = await store.read(scope, docs.fingerprint);
    await store.close();
    store = await open(scope, filename);
    expect(
      await controller(store, docs).inspect(),
      LegalAcceptanceState.accepted,
    );
    final newer = bundle(version: 'fixture-2');
    expect(
      await controller(store, newer).inspect(),
      LegalAcceptanceState.required,
    );
    expect(
      await controller(store, newer).accept(intent(newer)),
      LegalAcceptanceState.accepted,
    );
    expect(await store.read(scope, docs.fingerprint), raw);
  });

  test(
    'stale writer cannot overwrite receipt from a second open handle',
    () async {
      final second = await open(scope, filename);
      try {
        expect(await store.read(scope, docs.fingerprint), isNull);
        expect(await second.read(scope, docs.fingerprint), isNull);
        expect(
          await store.writeIfUnchanged(scope, docs.fingerprint, null, 'first'),
          isTrue,
        );
        expect(
          await second.writeIfUnchanged(
            scope,
            docs.fingerprint,
            null,
            'second',
          ),
          isFalse,
        );
        expect(await second.read(scope, docs.fingerprint), 'first');
        expect(
          await second.writeIfUnchanged(
            scope,
            docs.fingerprint,
            'first',
            'repair',
          ),
          isTrue,
        );
        expect(
          await store.writeIfUnchanged(
            scope,
            docs.fingerprint,
            'first',
            'stale',
          ),
          isFalse,
        );
        expect(await store.read(scope, docs.fingerprint), 'repair');
      } finally {
        await second.close();
      }
    },
  );

  test(
    'scope mismatch and invalid fingerprint blocked without writes',
    () async {
      await expectLater(
        Future.sync(() => store.read(other, docs.fingerprint)),
        throwsStateError,
      );
      await expectLater(
        store.writeIfUnchanged(other, docs.fingerprint, null, 'wrong'),
        throwsStateError,
      );
      await expectLater(
        Future.sync(() => store.read(scope, 'bad')),
        throwsStateError,
      );
      expect(await store.read(scope, docs.fingerprint), isNull);
    },
  );

  test('renamed account database does not become a new valid store', () async {
    expect(
      await controller(store, docs).accept(intent(docs)),
      LegalAcceptanceState.accepted,
    );
    await store.close();
    final copied = '${dir.path}/skolary_legal_fixture_v1_$other.sqlite';
    await File(filename).copy(copied);
    await expectLater(open(other, copied), throwsStateError);
  });

  test('closed store and unapproved location unavailable', () async {
    await expectLater(
      open(scope, '${dir.path}/school_$scope.sqlite'),
      throwsArgumentError,
    );
    await store.close();
    expect(
      await controller(store, docs).inspect(),
      LegalAcceptanceState.unavailable,
    );
    expect(
      await controller(store, docs).accept(intent(docs)),
      LegalAcceptanceState.unavailable,
    );
  });
}
