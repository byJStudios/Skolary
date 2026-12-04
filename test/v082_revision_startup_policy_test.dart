import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/data/storage/sqlite_sync_storage.dart';
import 'package:schul_manager_2/data/sync/revision_startup_policy.dart';
import 'package:schul_manager_2/data/school_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ffi.sqfliteFfiInit);
  final name = JStudiosSchoolRepository.scopedFileName(
    'startup-fixture',
    'account-a',
  );
  final other = JStudiosSchoolRepository.scopedFileName(
    'startup-fixture',
    'account-b',
  );
  final scope = name.substring(7, 71);
  RevisionStartupRoute route(
    RevisionStartupStorage storage, {
    bool requested = false,
    bool enabled = true,
    bool platform = true,
    String? authorized,
    bool inspection = false,
    bool optIn = false,
  }) => RevisionStartupPolicy.choose(
    previewRequested: requested,
    writePreviewEnabled: enabled,
    supportedPlatform: platform,
    accountScope: name,
    authorizedScope: authorized ?? name,
    storage: storage,
    localInspectionOnly: inspection,
    requireLocalIntent: optIn,
  );

  test('startup matrix is fail closed, exact account and both compile gates required', () {
    expect(
      route(RevisionStartupStorage.unselected),
      RevisionStartupRoute.legacy,
    );
    expect(
      route(RevisionStartupStorage.locked),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(RevisionStartupStorage.unavailable),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(RevisionStartupStorage.unselected, requested: true),
      RevisionStartupRoute.revisionPreview,
    );
    expect(
      route(RevisionStartupStorage.locked, requested: true),
      RevisionStartupRoute.revisionPreview,
    );
    expect(
      route(RevisionStartupStorage.unavailable, requested: true),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(RevisionStartupStorage.unselected, requested: true, enabled: false),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(
        RevisionStartupStorage.unselected,
        requested: true,
        platform: false,
      ),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(
        RevisionStartupStorage.unselected,
        requested: true,
        authorized: other,
      ),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(RevisionStartupStorage.unselected, requested: true, authorized: ''),
      RevisionStartupRoute.localOnly,
    );
  });

  test('regular pilot retains legacy until explicit local intent, then never falls back', () {
    expect(
      route(RevisionStartupStorage.unselected, requested: true, optIn: true),
      RevisionStartupRoute.legacy,
    );
    expect(
      route(
        RevisionStartupStorage.unselected,
        requested: true,
        optIn: true,
        authorized: other,
      ),
      RevisionStartupRoute.legacy,
    );
    expect(
      route(RevisionStartupStorage.locked, requested: true, optIn: true),
      RevisionStartupRoute.revisionPreview,
    );
    expect(
      route(
        RevisionStartupStorage.locked,
        requested: true,
        optIn: true,
        authorized: other,
      ),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(
        RevisionStartupStorage.locked,
        requested: true,
        optIn: true,
        enabled: false,
      ),
      RevisionStartupRoute.localOnly,
    );
    expect(
      route(RevisionStartupStorage.unavailable, requested: true, optIn: true),
      RevisionStartupRoute.localOnly,
    );
  });
  test('local inspection overrides all other startup choices', () {
    for (final storage in RevisionStartupStorage.values) {
      expect(route(storage, inspection: true), RevisionStartupRoute.localOnly);
      expect(
        route(storage, requested: true, inspection: true),
        RevisionStartupRoute.localOnly,
      );
    }
  });

  test('inspection never creates a missing database; durable cutover survives reopen', () async {
    final dir = await Directory.systemTemp.createTemp('startup-fixture-');
    final path = '${dir.path}/skolary_revision_v1_$scope.sqlite';
    final factory = ffi.databaseFactoryFfi;
    Future<RevisionStartupStorage> inspect() =>
        SqliteSyncStorage.inspectRevisionLocation(
          factory: factory,
          scope: scope,
          databasePath: path,
        );
    try {
      expect(await inspect(), RevisionStartupStorage.unselected);
      expect(await File(path).exists(), isFalse);
      final store = await SqliteSyncStorage.openRevision(
        factory: factory,
        scope: scope,
        databasePath: path,
      );
      try {
        expect(await inspect(), RevisionStartupStorage.unavailable);
        await store.recordCutoverIntent(scope);
        await store.recordCutoverIntent(scope);
      } finally {
        await store.close();
      }
      expect(await inspect(), RevisionStartupStorage.locked);
      expect(route(await inspect()), RevisionStartupRoute.localOnly);
      final wrong = await SqliteSyncStorage.inspectRevisionLocation(
        factory: factory,
        scope: other.substring(7, 71),
        databasePath: path,
      );
      expect(wrong, RevisionStartupStorage.unavailable);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('malformed database never selects legacy', () async {
    final dir = await Directory.systemTemp.createTemp('startup-corrupt-');
    final path = '${dir.path}/skolary_revision_v1_$scope.sqlite';
    try {
      await File(path).writeAsString('not sqlite');
      expect(
        await SqliteSyncStorage.inspectRevisionLocation(
          factory: ffi.databaseFactoryFfi,
          scope: scope,
          databasePath: path,
        ),
        RevisionStartupStorage.unavailable,
      );
      expect(await File(path).readAsString(), 'not sqlite');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
