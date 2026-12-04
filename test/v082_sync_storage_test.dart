import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:schul_manager_2/data/storage/sync_storage.dart';
import 'package:schul_manager_2/data/storage/sync_storage_native.dart';
import 'package:schul_manager_2/data/storage/sync_storage_unsupported.dart'
    as unsupported;
import 'package:schul_manager_2/data/sync/sync_service.dart';

void main() {
  late Directory root;
  final scope = List.filled(64, 'a').join();
  final second = List.filled(64, 'b').join();
  setUp(() async {
    root = await Directory.systemTemp.createTemp('skolary_sync_storage_');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'native merge base preserves existing path and account separation',
    () async {
      final store = NativeSyncStorage(rootDirectory: root.path);
      final first = utf8.encode('{"synthetic":1}');
      final next = utf8.encode('{"synthetic":2}');
      expect(await store.readBase(scope), isNull);
      await store.writeBase(scope, first);
      expect(await store.readBase(scope), utf8.decode(first));
      expect(await store.readBase(second), isNull);
      final file = File(
        path.join(
          root.path,
          'jstudios_sync_bases',
          scope,
          'last_good_base_v080.json',
        ),
      );
      expect(await file.readAsBytes(), first);
      await store.writeBase(scope, next);
      expect(await file.readAsBytes(), next);
      expect(await File('${file.path}.tmp').exists(), isFalse);
    },
  );

  test(
    'native backups retain verified bytes and reject path traversal',
    () async {
      final store = NativeSyncStorage(rootDirectory: root.path);
      final bytes = utf8.encode('{"synthetic":true}');
      final backup = await store.writeBackup(scope, 'merge_local', bytes);
      expect(
        path.dirname(backup),
        path.join(root.path, 'jstudios_sync_backups', scope),
      );
      expect(path.basename(backup), startsWith('merge_local_'));
      expect(await File(backup).readAsBytes(), bytes);
      await expectLater(
        store.writeBackup(scope, '../escape', bytes),
        throwsArgumentError,
      );
      await expectLater(store.readBase('../escape'), throwsArgumentError);
    },
  );

  test(
    'unsupported recovery storage fails closed and has a safe error',
    () async {
      final store = unsupported.createSyncStorage();
      expect(await store.readBase(scope), isNull);
      await expectLater(
        store.writeBase(scope, [1]),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      await expectLater(
        store.writeBackup(scope, 'merge_local', [1]),
        throwsA(isA<SyncStorageUnavailable>()),
      );
      expect(
        JStudiosV080SyncService.safeErrorMessage(
          const SyncStorageUnavailable(),
        ),
        contains('L01'),
      );
    },
  );
}
