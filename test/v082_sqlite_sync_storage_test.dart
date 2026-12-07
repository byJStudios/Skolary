import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/storage/sync_storage.dart';

void main() {
  final scope = List.filled(64, 'a').join();
  final other = List.filled(64, 'b').join();
  late Directory dir;
  late String file;
  Future<SqliteSyncStorage> open() => SqliteSyncStorage.open(
    factory: ffi.databaseFactoryFfi,
    scope: scope,
    databasePath: file,
  );
  setUpAll(ffi.sqfliteFfiInit);
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('skolary-sqlite-sync-');
    file = path.join(dir.path, 'skolary_sync_probe_v1_$scope.sqlite');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'base replacement and immutable backup survive closing the database',
    () async {
      var store = await open();
      expect(await store.readBase(scope), isNull);
      await store.writeBase(scope, utf8.encode('first'));
      final ref = await store.writeBackup(
        scope,
        'merge_local',
        utf8.encode('first'),
      );
      await store.writeBase(scope, utf8.encode('second'));
      final ref2 = await store.writeBackup(
        scope,
        'merge_local',
        utf8.encode('second'),
      );
      expect(ref2, isNot(ref));
      await store.close();
      store = await open();
      try {
        expect(await store.readBase(scope), 'second');
        expect(await store.readBackup(scope, ref), 'first');
        expect(await store.readBackup(scope, ref2), 'second');
        await expectLater(store.readBase(other), throwsArgumentError);
        await expectLater(
          store.readBackup(scope, 'browser-sync:$other:fake'),
          throwsArgumentError,
        );
        await expectLater(
          store.writeBackup(scope, '../escape', [1]),
          throwsArgumentError,
        );
        await expectLater(
          store.writeBase(scope, []),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        expect(await store.readBase(scope), 'second');
      } finally {
        await store.close();
      }
    },
  );
  test(
    'browser confirmation atomically advances only matching base and intent',
    () async {
      var store = await open();
      await store.writeBase(scope, utf8.encode('old'));
      await expectLater(
        store.prepareBrowserWrite(
          scope,
          expectedBase: 'wrong',
          bytes: utf8.encode('intent'),
          localRecovery: 'local',
          cloudRecovery: 'cloud',
        ),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect(await store.readPendingWrite(scope), isNull);
      await store.prepareBrowserWrite(
        scope,
        expectedBase: 'old',
        bytes: utf8.encode('intent'),
        localRecovery: 'local',
        cloudRecovery: 'cloud',
      );
      await store.close();
      store = await open();
      try {
        expect(await store.readBase(scope), 'old');
        expect(await store.readPendingWrite(scope), 'intent');
        expect(await store.readPendingBrowserRecovery(scope, 'intent'), (
          local: 'local',
          cloud: 'cloud',
        ));
        await expectLater(
          store.clearPendingWrite(scope, 'intent'),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        await expectLater(
          store.confirmBrowserWrite(
            scope,
            expectedBase: 'wrong',
            expectedPending: 'intent',
            bytes: utf8.encode('new'),
          ),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        await expectLater(
          store.confirmBrowserWrite(
            scope,
            expectedBase: 'old',
            expectedPending: 'wrong',
            bytes: utf8.encode('new'),
          ),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        await expectLater(
          store.replaceConfirmedBase(
            scope,
            expected: 'old',
            bytes: utf8.encode('other'),
          ),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        expect(await store.readBase(scope), 'old');
        expect(await store.readPendingWrite(scope), 'intent');
        await store.confirmBrowserWrite(
          scope,
          expectedBase: 'old',
          expectedPending: 'intent',
          bytes: utf8.encode('new'),
        );
        expect(await store.readBase(scope), 'new');
        expect(await store.readPendingWrite(scope), isNull);
        expect(await store.readBrowserWriteRecovery(scope), (
          local: 'local',
          cloud: 'cloud',
        ));
        await store.prepareBrowserWrite(
          scope,
          expectedBase: 'new',
          bytes: utf8.encode('second'),
          localRecovery: 'new local',
          cloudRecovery: 'new cloud',
        );
        expect(await store.readBrowserWriteRecovery(scope), (
          local: 'local',
          cloud: 'cloud',
        ));
        await store.cancelUnsentBrowserWrite(scope, 'second');
        expect(await store.readPendingWrite(scope), isNull);
        expect(await store.readBrowserWriteRecovery(scope), (
          local: 'local',
          cloud: 'cloud',
        ));
        await store.close();
        store = await open();
        expect(await store.readBase(scope), 'new');
        expect(await store.readPendingWrite(scope), isNull);
      } finally {
        await store.close();
      }
    },
  );

  test(
    'receive ancestor rotates only with an exact successful base replacement',
    () async {
      var store = await open();
      await store.writeBase(scope, utf8.encode('first'));
      await store.replaceConfirmedBase(
        scope,
        expected: 'first',
        bytes: utf8.encode('second'),
        preserveReceiveAncestor: true,
      );
      await expectLater(
        store.replaceConfirmedBase(
          scope,
          expected: 'stale',
          bytes: utf8.encode('third'),
          preserveReceiveAncestor: true,
        ),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect(await store.readBase(scope), 'second');
      expect(await store.readBrowserReceiveRecovery(scope), 'first');
      await store.close();
      store = await open();
      try {
        expect(await store.readBrowserReceiveRecovery(scope), 'first');
        await store.replaceConfirmedBase(
          scope,
          expected: 'second',
          bytes: utf8.encode('third'),
          preserveReceiveAncestor: true,
        );
        expect(await store.readBase(scope), 'third');
        expect(await store.readBrowserReceiveRecovery(scope), 'second');
        await store.replaceConfirmedBase(
          scope,
          expected: 'third',
          bytes: utf8.encode('metadata'),
        );
        expect(await store.readBrowserReceiveRecovery(scope), 'second');
      } finally {
        await store.close();
      }
    },
  );

  test('modified digest or payload rejected before use', () async {
    final store = await open();
    await store.writeBase(scope, utf8.encode('first'));
    await store.close();
    final db = await ffi.databaseFactoryFfi.openDatabase(file);
    await db.update('sync_artifacts', {'payload': 'corrupted'});
    await db.close();
    final reopened = await open();
    try {
      await expectLater(
        reopened.readBase(scope),
        throwsA(isA<SyncStorageUnavailable>()),
      );
    } finally {
      await reopened.close();
    }
  });
  test('scope cannot use other account database path', () async {
    await expectLater(
      SqliteSyncStorage.open(
        factory: ffi.databaseFactoryFfi,
        scope: other,
        databasePath: file,
      ),
      throwsArgumentError,
    );
  });
  test('recovery cap fails closed without deleting older backups', () async {
    final store = await open();
    try {
      final first = await store.writeBackup(scope, 'before_import', [65]);
      for (var i = 1; i < SqliteSyncStorage.maxBackups; i++) {
        await store.writeBackup(scope, 'before_import', [66]);
      }
      await expectLater(
        store.writeBackup(scope, 'before_import', [67]),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect(await store.readBackup(scope, first), 'A');
    } finally {
      await store.close();
    }
  });
  test('duplicate open is refused until the original lease closes', () async {
    final store = await open();
    await expectLater(open(), throwsA(isA<SyncStorageUnavailable>()));
    await store.close();
    await store.close();
    final reopened = await open();
    await reopened.close();
  });
  test('pending intent persists and cannot be overwritten or cleared by another scope', () async {
    var store = await open();
    await store.writeBase(scope, utf8.encode('baseline'));
    await store.preparePendingWrite(scope, utf8.encode('pending original'));
    await store.close();
    store = await open();
    try {
      expect(await store.readPendingWrite(scope), 'pending original');
      await expectLater(
        store.preparePendingWrite(scope, utf8.encode('replacement')),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      await expectLater(
        store.clearPendingWrite(scope, 'replacement'),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      await expectLater(store.readPendingWrite(other), throwsArgumentError);
      expect(await store.readPendingWrite(scope), 'pending original');
      await store.clearPendingWrite(scope, 'pending original');
      expect(await store.readPendingWrite(scope), isNull);
      expect(await store.readBase(scope), 'baseline');
    } finally {
      await store.close();
    }
  });

  test(
    'initial baseline write refuses existing base and pending intent',
    () async {
      final store = await open();
      try {
        await store.preparePendingWrite(scope, utf8.encode('pending'));
        await expectLater(
          store.prepareInitialBase(scope, utf8.encode('base')),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        expect(await store.readBase(scope), isNull);
        await store.clearPendingWrite(scope, 'pending');
        await store.prepareInitialBase(scope, utf8.encode('base'));
        await expectLater(
          store.prepareInitialBase(scope, utf8.encode('other')),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        expect(await store.readBase(scope), 'base');
      } finally {
        await store.close();
      }
    },
  );
  test(
    'revision journal is physically separate and rejects legacy mutators',
    () async {
      final legacy = await open();
      final revisionFile = path.join(
        dir.path,
        'skolary_revision_v1_$scope.sqlite',
      );
      final revision = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath: revisionFile,
      );
      try {
        await legacy.writeBase(scope, utf8.encode('legacy base'));
        expect(revision.isRevisionStore, isTrue);
        expect(legacy.isRevisionStore, isFalse);
        expect(await revision.readBase(scope), isNull);
        await revision.prepareRevisionIntent(
          scope,
          expectedBase: null,
          bytes: utf8.encode('revision intent'),
        );
        await expectLater(
          revision.writeBase(scope, utf8.encode('wrong')),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        await expectLater(
          revision.clearPendingWrite(scope, 'revision intent'),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        await expectLater(
          legacy.prepareRevisionIntent(
            scope,
            expectedBase: 'legacy base',
            bytes: utf8.encode('wrong'),
          ),
          throwsA(isA<SyncStorageUnavailable>()),
        );
        expect(await legacy.readBase(scope), 'legacy base');
        expect(await legacy.readPendingWrite(scope), isNull);
        expect(await revision.readPendingWrite(scope), 'revision intent');
        await expectLater(
          SqliteSyncStorage.openRevision(
            factory: ffi.databaseFactoryFfi,
            scope: scope,
            databasePath: file,
          ),
          throwsArgumentError,
        );
      } finally {
        await revision.close();
        await legacy.close();
      }
      final reopened = await SqliteSyncStorage.openRevision(
        factory: ffi.databaseFactoryFfi,
        scope: scope,
        databasePath: revisionFile,
      );
      try {
        expect(await reopened.readPendingWrite(scope), 'revision intent');
      } finally {
        await reopened.close();
      }
    },
  );
  test(
    'archive capacity covers two full histories and preflights before claims',
    () async {
      final revisionFile = path.join(
        dir.path,
        'skolary_revision_v1_$scope.sqlite',
      );
      Future<SqliteSyncStorage> openRevision() =>
          SqliteSyncStorage.openRevision(
            factory: ffi.databaseFactoryFfi,
            scope: scope,
            databasePath: revisionFile,
          );
      String id(int n) => n.toRadixString(16).padLeft(64, '0');
      var store = await openRevision();
      await store.replaceRevisionBase(
        scope,
        expected: null,
        bytes: utf8.encode('base'),
      );
      await store.close();
      final db = await ffi.databaseFactoryFfi.openDatabase(revisionFile);
      try {
        final batch = db.batch();
        for (var n = 0; n < 1535; n++) {
          final raw = 'skolary-archive-attempt-v1:revision:${id(n)}';
          batch.insert('sync_artifacts', {
            'artifact': 'archive_revision_${id(n)}',
            'scope': scope,
            'payload': raw,
            'digest': sha256.convert(utf8.encode(raw)).toString(),
          });
        }
        await batch.commit(noResult: true);
      } finally {
        await db.close();
      }
      store = await openRevision();
      try {
        final missing = {for (var n = 1535; n < 2047; n++) id(n)};
        final index = id(3000);
        expect(
          await store.canClaimArchiveAttempts(
            scope,
            missing,
            index,
            expectedBase: 'base',
          ),
          isTrue,
        );
        expect(
          await store.canClaimArchiveAttempts(
            scope,
            {id(0)},
            index,
            expectedBase: 'base',
          ),
          isFalse,
        );
        expect(
          await store.canClaimArchiveAttempts(
            scope,
            missing,
            index,
            expectedBase: 'changed',
          ),
          isFalse,
        );
        expect(
          await store.claimArchiveAttempt(
            scope,
            'revision',
            id(4000),
            expectedBase: 'base',
          ),
          isTrue,
        );
        expect(
          await store.canClaimArchiveAttempts(
            scope,
            missing,
            index,
            expectedBase: 'base',
          ),
          isFalse,
        );
        expect(
          await store.canClaimArchiveAttempts(
            scope,
            {...missing}..remove(id(2046)),
            index,
            expectedBase: 'base',
          ),
          isTrue,
        );
        expect(
          await store.claimArchiveAttempt(
            scope,
            'revision',
            id(0),
            expectedBase: 'base',
          ),
          isFalse,
        );
      } finally {
        await store.close();
      }
    },
  );

  test(
    'recovery claim is one-shot and survives completion and reopen',
    () async {
      final revisionFile = path.join(
        dir.path,
        'skolary_revision_v1_$scope.sqlite',
      );
      Future<SqliteSyncStorage> openRevision() =>
          SqliteSyncStorage.openRevision(
            factory: ffi.databaseFactoryFfi,
            scope: scope,
            databasePath: revisionFile,
          );
      final id = '1' * 64, ticket = '2' * 64;
      var store = await openRevision();
      try {
        await store.replaceRevisionBase(
          scope,
          expected: null,
          bytes: utf8.encode('origin'),
        );
        await store.prepareRevisionIntent(
          scope,
          expectedBase: 'origin',
          bytes: utf8.encode('pending'),
        );
        Future<bool> claim(String base, String pending) =>
            store.claimRevisionRetry(
              scope,
              revisionId: id,
              ticket: ticket,
              expectedBase: base,
              expectedPending: pending,
            );
        expect(await claim('stale', 'pending'), isFalse);
        expect(await claim('origin', 'stale'), isFalse);
        expect(await store.readRevisionRetry(scope, id), isNull);
        final claims = await Future.wait([
          claim('origin', 'pending'),
          claim('origin', 'pending'),
        ]);
        expect(claims.where((v) => v), hasLength(1));
        final marker = await store.readRevisionRetry(scope, id);
        expect(marker, isNotNull);
        await store.close();
        store = await openRevision();
        expect(await claim('origin', 'pending'), isFalse);
        expect(await store.readRevisionRetry(scope, id), marker);
        await store.completeRevisionIntent(
          scope,
          expectedBase: 'origin',
          expectedPending: 'pending',
          bytes: utf8.encode('next'),
        );
        expect(await store.readRevisionRetry(scope, id), marker);
        expect(await store.readPendingWrite(scope), isNull);
      } finally {
        await store.close();
      }
    },
  );

  test('bridge adoption is atomic and rejects changed journal', () async {
    final revisionFile = path.join(
      dir.path,
      'skolary_revision_v1_$scope.sqlite',
    );
    Future<SqliteSyncStorage> openRevision() => SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: revisionFile,
    );
    final first = '1' * 64, second = '2' * 64;
    final firstSeal = '3' * 64, secondSeal = '4' * 64;
    var store = await openRevision();
    try {
      await store.replaceRevisionBase(
        scope,
        expected: null,
        bytes: utf8.encode('origin'),
      );
      await store.recordEpochFence(scope, first, 'observed', firstSeal);
      final stale = await store.readEpochState(scope);
      await store.recordEpochFence(scope, second, 'observed', secondSeal);
      Future<void> adopt(Map<String, String> artifacts) =>
          store.adoptEpochBridge(
            scope,
            firstRoot: first,
            firstSeal: firstSeal,
            secondRoot: second,
            secondSeal: secondSeal,
            expectedBase: 'origin',
            expectedArtifacts: artifacts,
            intermediateBase: utf8.encode('middle'),
            finalBase: utf8.encode('tail'),
            carryIntent: utf8.encode('pending'),
          );
      await expectLater(
        adopt(stale.artifacts),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      final current = await store.readEpochState(scope);
      expect(current.base, 'origin');
      expect(current.pending, isNull);
      expect(
        current.artifacts.keys.where((k) => k.startsWith('epoch_adopt_')),
        isEmpty,
      );
      await adopt(current.artifacts);
      await store.close();
      store = await openRevision();
      final reopened = await store.readEpochState(scope);
      expect(reopened.base, 'tail');
      expect(reopened.pending, 'pending');
      final one = jsonDecode(reopened.artifacts['epoch_adopt_$first']!) as Map;
      final two = jsonDecode(reopened.artifacts['epoch_adopt_$second']!) as Map;
      expect(one['format'], 'skolary-epoch-bridge-adoption-v1');
      expect(two['format'], 'skolary-epoch-multicarry-adoption-v1');
      expect(one['oldBase'], 'origin');
      expect(one['newBase'], two['oldBase']);
      expect(two['newBase'], 'tail');
      await expectLater(
        adopt(reopened.artifacts),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect((await store.readEpochState(scope)).artifacts, reopened.artifacts);
    } finally {
      await store.close();
    }
  });

  test('epoch journal snapshot retains all historical receipts and current pending state', () async {
    final revisionFile = path.join(
      dir.path,
      'skolary_revision_v1_$scope.sqlite',
    );
    Future<SqliteSyncStorage> openRevision() => SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: revisionFile,
    );
    final legacy = await open();
    try {
      await expectLater(
        legacy.readEpochState(scope),
        throwsA(isA<SyncStorageUnavailable>()),
      );
    } finally {
      await legacy.close();
    }
    final first = '1' * 64, second = '2' * 64;
    final firstSeal = '3' * 64, secondSeal = '4' * 64;
    var store = await openRevision();
    try {
      expect((await store.readEpochState(scope)).artifacts, isEmpty);
      await store.replaceRevisionBase(
        scope,
        expected: null,
        bytes: utf8.encode('origin'),
      );
      await store.recordEpochFence(scope, first, 'observed', firstSeal);
      await store.adoptEpochLineage(
        scope,
        predecessor: first,
        sealId: firstSeal,
        expectedBase: 'origin',
        nextBase: utf8.encode('first'),
      );
      await store.recordEpochFence(scope, second, 'observed', secondSeal);
      await store.adoptEpochLineage(
        scope,
        predecessor: second,
        sealId: secondSeal,
        expectedBase: 'first',
        nextBase: utf8.encode('second'),
      );
      await store.prepareRevisionIntent(
        scope,
        expectedBase: 'second',
        bytes: utf8.encode('pending'),
      );
    } finally {
      await store.close();
    }
    store = await openRevision();
    try {
      final snapshot = await store.readEpochState(scope);
      expect(snapshot.base, 'second');
      expect(snapshot.pending, 'pending');
      expect(snapshot.frozen, isFalse);
      expect(snapshot.artifacts.keys.toSet(), {
        'epoch_observed_$first',
        'epoch_observed_$second',
        'epoch_adopt_$first',
        'epoch_adopt_$second',
      });
      expect(
        snapshot.artifacts['epoch_adopt_$first'],
        await store.readEpochAdoption(scope, first),
      );
      expect(() => snapshot.artifacts.clear(), throwsUnsupportedError);
      expect((await store.readEpochState(scope)).artifacts, snapshot.artifacts);
      await expectLater(store.readEpochState(other), throwsArgumentError);
    } finally {
      await store.close();
    }
    final db = await ffi.databaseFactoryFfi.openDatabase(revisionFile);
    await db.update(
      'sync_artifacts',
      {'payload': 'corrupt'},
      where: 'artifact = ?',
      whereArgs: ['epoch_adopt_$first'],
    );
    await db.close();
    store = await openRevision();
    try {
      await expectLater(
        store.readEpochState(scope),
        throwsA(isA<SyncStorageUnavailable>()),
      );
    } finally {
      await store.close();
    }
  });

  test('account revision adapter remains disabled by default', () async {
    await expectLater(
      SqliteSyncStorage.openAccountRevision(
        schoolFileName: 'school_$scope.sqlite',
        active: () => true,
      ),
      throwsUnsupportedError,
    );
  });
  test('private sync baseline cannot open on native platform', () async {
    await expectLater(
      SqliteSyncStorage.openPrivate('school_$scope.sqlite'),
      throwsUnsupportedError,
    );
  });
}
