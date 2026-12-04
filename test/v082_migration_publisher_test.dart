import 'dart:io';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_migration_publisher.dart';
import 'package:schul_manager_2/data/sync/revision_probe_transport.dart';
import 'package:schul_manager_2/domain/sync/revision_migration_anchor.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';

import 'support/revision_probe_cloud.dart';

const nonce = '1234567890abcdef1234567890abcdef';
const tenant = RevisionProbeTransport.tenant;
const user = 'synthetic-$nonce';
RevisionMigrationReview review([String etag = 'v1']) {
  final snapshot = JStudiosV080Snapshot(
    tables: {
      for (final table in JStudiosV080SafeMerger.keys.keys)
        table: table == 'subjects'
            ? [
                {'id': 1, 'name': 'Fixture'},
              ]
            : [],
    },
  );
  final raw = JStudiosV080CloudDocument(
    tenantId: tenant,
    userId: user,
    writer: 'fixture',
    writtenAt: DateTime.utc(2026),
    snapshot: snapshot,
  ).toJson();
  return RevisionMigrationReview.compare(
    tenant: tenant,
    user: user,
    local: snapshot,
    itemId: 'legacy-fixture',
    etag: etag,
    legacyRaw: raw,
    pendingLegacyWrite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  late Directory dir;
  late SqliteSyncStorage storage;
  late RevisionProbeCloud fixture;
  late RevisionProbeTransport cloud;
  late RevisionMigrationReview current;
  late bool active, approved;
  final scope = JStudiosSchoolRepository.scopedFileName(
    tenant,
    user,
  ).substring(7, 71);
  Future<SqliteSyncStorage> open() => SqliteSyncStorage.openRevision(
    factory: ffi.databaseFactoryFfi,
    scope: scope,
    databasePath: '${dir.path}/skolary_revision_v1_$scope.sqlite',
  );
  RevisionMigrationPublisher publisher() => RevisionMigrationPublisher(
    cloud: cloud,
    storage: storage,
    inspect: () async => current,
    mayPublish: () => approved,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('migration-publisher-');
    storage = await open();
    fixture = RevisionProbeCloud(nonce);
    active = true;
    approved = true;
    current = review();
    cloud = RevisionProbeTransport(
      nonce: nonce,
      client: fixture.client,
      token: 'synthetic-revision-token',
      active: () => active,
    );
  });
  tearDown(() async {
    await storage.close();
    fixture.client.close();
    await dir.delete(recursive: true);
  });
  test(
    'manifest and deterministic root published once and verified after reopen',
    () async {
      expect(
        await publisher().publish(current),
        MigrationPublicationStatus.complete,
      );
      expect(fixture.files[fixture.manifestName], current.anchor!.encode());
      expect(fixture.files[fixture.name(current.root!.id)], current.root!.raw);
      expect(fixture.attempts.values, everyElement(1));
      expect(fixture.attempts.length, 2);
      await storage.close();
      storage = await open();
      expect(
        await publisher().publish(current),
        MigrationPublicationStatus.complete,
      );
      expect(fixture.attempts.values, everyElement(1));
    },
  );
  test('foreign manifest blocks root without any PUT', () async {
    fixture.files[fixture.manifestName] = review('v2').anchor!.encode();
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.competingManifest,
    );
    expect(fixture.attempts, isEmpty);
  });
  test('unconfirmed manifest absent after restart never repeats PUT', () async {
    fixture.rejectCommit = true;
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.manifestUnconfirmed,
    );
    await storage.close();
    storage = await open();
    fixture.rejectCommit = false;
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.manifestUnconfirmed,
    );
    expect(fixture.attempts, {fixture.manifestName: 1});
    expect(fixture.files, isEmpty);
  });
  test('unconfirmed root absent after restart never repeats PUT', () async {
    fixture.files[fixture.manifestName] = current.anchor!.encode();
    fixture.rejectCommit = true;
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.rootUnconfirmed,
    );
    await storage.close();
    storage = await open();
    fixture.rejectCommit = false;
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.rootUnconfirmed,
    );
    expect(fixture.attempts, {fixture.name(current.root!.id): 1});
  });
  test(
    'response loss on manifest and root recovers through readback',
    () async {
      fixture.loseCommitResponse = true;
      expect(
        await publisher().publish(current),
        MigrationPublicationStatus.complete,
      );
      expect(fixture.attempts.length, 2);
      expect(fixture.attempts.values, everyElement(1));
    },
  );
  test('late legacy drift after manifest freezes before root', () async {
    final initial = current;
    fixture.beforePut = () async {
      current = review('v2');
    };
    expect(
      await publisher().publish(initial),
      MigrationPublicationStatus.legacyChanged,
    );
    expect(fixture.attempts, {fixture.manifestName: 1});
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.competingManifest,
    );
  });
  test('orphan root without manifest is never adopted', () async {
    fixture.files[fixture.name(current.root!.id)] = current.root!.raw;
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.blocked,
    );
    expect(fixture.attempts, isEmpty);
  });
  test('competing devices cannot publish two migration roots', () async {
    final secondDir = await Directory.systemTemp.createTemp('migration-race-');
    final secondStorage = await SqliteSyncStorage.openRevision(
      factory: ffi.databaseFactoryFfi,
      scope: scope,
      databasePath: '${secondDir.path}/skolary_revision_v1_$scope.sqlite',
    );
    final secondReview = review('v2');
    final secondCloud = RevisionProbeTransport(
      nonce: nonce,
      client: fixture.client,
      token: 'synthetic-revision-token',
      active: () => active,
    );
    final second = RevisionMigrationPublisher(
      cloud: secondCloud,
      storage: secondStorage,
      inspect: () async => secondReview,
      mayPublish: () => true,
    );
    final barrier = Completer<void>();
    var arrivals = 0;
    fixture.beforePut = () async {
      if (++arrivals == 2) barrier.complete();
      if (arrivals <= 2) {
        await barrier.future.timeout(const Duration(seconds: 5));
      }
    };
    try {
      final results = await Future.wait([
        publisher().publish(current),
        second.publish(secondReview),
      ]);
      expect(
        results.where((r) => r == MigrationPublicationStatus.complete),
        hasLength(1),
      );
      expect(
        results.where((r) => r == MigrationPublicationStatus.competingManifest),
        hasLength(1),
      );
      expect(fixture.files.length, 2);
      final winner = results.first == MigrationPublicationStatus.complete
          ? current
          : secondReview;
      expect(fixture.files[fixture.manifestName], winner.anchor!.encode());
      expect(fixture.files[fixture.name(winner.root!.id)], winner.root!.raw);
    } finally {
      await secondStorage.close();
      await secondDir.delete(recursive: true);
    }
  });

  test('explicit approval required', () async {
    approved = false;
    expect(
      await publisher().publish(current),
      MigrationPublicationStatus.reviewRequired,
    );
    expect(fixture.requests, 0);
  });
}
