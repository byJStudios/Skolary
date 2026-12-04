import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/sync/revision_migration_guard.dart';
import 'package:schul_manager_2/data/sync/revision_migration_preflight.dart';
import 'package:schul_manager_2/data/sync/revision_transport.dart';
import 'package:schul_manager_2/domain/sync/revision_migration_anchor.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/sync_revision.dart';

const user = MicrosoftUser(
  tenantId: 'tenant-fixture',
  id: 'user-fixture',
  email: 'fixture@example.invalid',
  displayName: 'Fixture',
);
JStudiosV080Snapshot snap([String name = 'A']) => JStudiosV080Snapshot(
  tables: {
    for (final table in JStudiosV080SafeMerger.keys.keys)
      table: table == 'subjects'
          ? [
              {'id': 1, 'name': name},
            ]
          : [],
  },
);
String doc(JStudiosV080Snapshot snapshot) => JStudiosV080CloudDocument(
  tenantId: user.tenantId,
  userId: user.id,
  writer: 'legacy',
  writtenAt: DateTime.utc(2026, 1, 1),
  snapshot: snapshot,
).toJson();
({RevisionMigrationAnchor anchor, SyncRevision root}) prepare({
  String etag = '"v1"',
  String? raw,
}) => RevisionMigrationAnchor.prepare(
  tenant: user.tenantId,
  user: user.id,
  itemId: 'item',
  etag: etag,
  legacyRaw: raw ?? doc(snap()),
);

class MemoryTransport implements RevisionTransport {
  MemoryTransport(this.revisions);
  final List<SyncRevision> revisions;
  bool running = true;
  int creates = 0;
  void Function()? afterCreate;
  @override
  String get tenantId => 'tenant-fixture';
  @override
  String get user => 'user-fixture';
  @override
  bool Function() get active =>
      () => running;
  @override
  bool get allowsSyntheticBootstrap => true;
  @override
  Future<SyncRevisionGraph> load({
    Set<String> previouslySeen = const {},
  }) async => SyncRevisionGraph(
    revisions,
    tenant: tenantId,
    user: user,
    previouslySeen: previouslySeen,
  );
  @override
  Future<void> create(SyncRevision revision) async {
    creates++;
    revisions.add(revision);
    afterCreate?.call();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  test(
    'migration anchor exact bytes and version deterministic across clients',
    () {
      final one = prepare(), two = prepare();
      expect(one.anchor.encode(), two.anchor.encode());
      expect(one.root.raw, two.root.raw);
      expect(
        RevisionMigrationAnchor.decode(
          one.anchor.encode(),
          tenant: user.tenantId,
          user: user.id,
        ).rootId,
        one.root.id,
      );
      expect(prepare(etag: '"v2"').root.id, isNot(one.root.id));
      expect(prepare(raw: ' ${doc(snap())}').root.id, isNot(one.root.id));
      expect(
        one.anchor.matches(itemId: 'item', etag: '"v1"', raw: doc(snap())),
        isTrue,
      );
      expect(
        one.anchor.matches(itemId: 'other', etag: '"v1"', raw: doc(snap())),
        isFalse,
      );
      expect(
        one.anchor.matches(itemId: 'item', etag: '"v2"', raw: doc(snap())),
        isFalse,
      );
      expect(
        () => RevisionMigrationAnchor.decode(
          one.anchor.encode(),
          tenant: user.tenantId,
          user: 'other',
        ),
        throwsFormatException,
      );
    },
  );
  test('migration cannot proceed with diverged local state, unresolved write or missing legacy', () {
    RevisionMigrationReview compare(
      JStudiosV080Snapshot local, {
      bool pending = false,
      String? raw,
      RevisionMigrationAnchor? previous,
    }) => RevisionMigrationReview.compare(
      tenant: user.tenantId,
      user: user.id,
      local: local,
      itemId: raw == null ? null : 'item',
      etag: raw == null ? null : '"v1"',
      legacyRaw: raw,
      pendingLegacyWrite: pending,
      previous: previous,
    );
    expect(
      compare(snap(), raw: doc(snap())).status,
      RevisionMigrationStatus.readyForReview,
    );
    expect(
      compare(snap('B'), raw: doc(snap())).status,
      RevisionMigrationStatus.localDiverged,
    );
    expect(
      compare(snap(), pending: true, raw: doc(snap())).status,
      RevisionMigrationStatus.pendingLegacyWrite,
    );
    expect(compare(snap()).status, RevisionMigrationStatus.legacyMissing);
    expect(
      compare(snap(), previous: prepare().anchor).status,
      RevisionMigrationStatus.legacyChanged,
    );
    expect(
      compare(snap(), raw: doc(snap('B')), previous: prepare().anchor).status,
      RevisionMigrationStatus.legacyChanged,
    );
  });
  test('migration guard never creates root, rejects old client drift and foreign parent', () async {
    final initial = prepare();
    final inner = MemoryTransport([initial.root]);
    LegacyVersion? legacy = (itemId: 'item', etag: '"v1"', raw: doc(snap()));
    final guard = MigrationGuardedRevisionTransport(
      inner: inner,
      anchor: initial.anchor,
      readLegacy: () async => legacy,
    );
    expect(guard.allowsSyntheticBootstrap, isFalse);
    expect((await guard.load()).heads, [initial.root.id]);
    await expectLater(guard.create(initial.root), throwsStateError);
    final edit = SyncRevision.create(
      JStudiosV080CloudDocument.parse(
        doc(snap('B')),
        user.tenantId,
        user.id,
        JStudiosV080SafeMerger.keys.keys.toSet(),
      ),
      [initial.root.id],
    );
    legacy = (itemId: 'item', etag: '"v2"', raw: doc(snap('C')));
    await expectLater(
      guard.create(edit),
      throwsA(isA<LegacyRevisionChanged>()),
    );
    expect(inner.creates, 0);
    legacy = (itemId: 'item', etag: '"v1"', raw: doc(snap()));
    await expectLater(guard.load(), throwsA(isA<LegacyRevisionChanged>()));
    final newGuard = MigrationGuardedRevisionTransport(
      inner: inner,
      anchor: initial.anchor,
      readLegacy: () async => legacy,
    );
    inner.afterCreate = () =>
        legacy = (itemId: 'item', etag: '"v3"', raw: doc(snap('Old client')));
    await expectLater(
      newGuard.create(edit),
      throwsA(isA<LegacyRevisionChanged>()),
    );
    expect(inner.creates, 1);
    expect(inner.revisions.last.raw, edit.raw);
    await expectLater(newGuard.load(), throwsA(isA<LegacyRevisionChanged>()));
  });
  test('guard rejects absent or wrong migrated root', () async {
    final initial = prepare();
    final guard = MigrationGuardedRevisionTransport(
      inner: MemoryTransport([prepare(etag: '"v2"').root]),
      anchor: initial.anchor,
      readLegacy: () async => (itemId: 'item', etag: '"v1"', raw: doc(snap())),
    );
    await expectLater(guard.load(), throwsA(isA<LegacyRevisionChanged>()));
  });
  test('native preflight verifies actual SQLite snapshot twice, read-only and detects race', () async {
    final temp = await Directory.systemTemp.createTemp('migration-preflight-');
    final repo = await JStudiosSchoolRepository.open(
      tenantId: user.tenantId,
      userId: user.id,
      rootDirectory: temp.path,
      factory: ffi.databaseFactoryFfi,
    );
    var reads = 0;
    var change = false;
    var pending = false;
    late String raw;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.path.endsWith('/content')) {
        return http.Response(
          raw,
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path.endsWith('/approot')) {
        return http.Response('{"id":"root"}', 200);
      }
      if (request.url.host == 'graph.microsoft.com') {
        expect(request.url.path, contains('school-records-v080-v1.json'));
        reads++;
        return http.Response(
          jsonEncode({
            'id': 'item',
            'eTag': change && reads > 2 ? '"v2"' : '"v1"',
            'size': utf8.encode(raw).length,
          }),
          200,
        );
      }
      return http.Response(raw, 200);
    });
    final preflight = RevisionMigrationPreflight(client: client);
    try {
      await repo.addSubject('Synthetic A');
      raw = doc(JStudiosV080Snapshot(tables: await repo.exportSyncTables()));
      Future<RevisionMigrationReview> check() => preflight.inspect(
        user: user,
        repository: repo,
        tokenProvider: () async => 'fixture',
        active: () => true,
        pendingLegacyWrite: () async => pending,
      );
      // The mocked native Graph /content route returns the exact bytes.
      final result = await check();
      expect(result.status, RevisionMigrationStatus.readyForReview);
      expect(reads, greaterThanOrEqualTo(2));
      pending = true;
      expect(
        (await check()).status,
        RevisionMigrationStatus.pendingLegacyWrite,
      );
      pending = false;
      change = true;
      reads = 0;
      final drift = await check();
      expect(drift.status, isNot(RevisionMigrationStatus.readyForReview));
      expect((await repo.subjects()).single.name, 'Synthetic A');
    } finally {
      preflight.dispose();
      client.close();
      await repo.close();
      await temp.delete(recursive: true);
    }
  });
}
