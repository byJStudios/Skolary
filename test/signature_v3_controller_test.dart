import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_controller.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_sync.dart';

import 'signature_v3_sync_test.dart' show MemoryCloud, MemoryStore, account;
import 'v082_signature_vault_codec_test.dart' show fixturePng;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List image;
  setUpAll(() async {
    image = await fixturePng(40);
  });
  test('automatic controller starts without a password, recovers offline, and syncs', () async {
    final store = MemoryStore(account), cloud = MemoryCloud();
    var online = false, opens = 0;
    final c = SignatureV3Controller(
      store: store,
      sessionActive: () => true,
      openCloud: (_) async {
        opens++;
        if (!online) throw StateError('offline');
        return cloud;
      },
    );
    try {
      store.edit({'A': image});
      await c.syncNow();
      expect(c.status, SignatureV3Status.offline);
      expect(store.value.snapshot.count, 1);
      online = true;
      await c.syncNow();
      expect(c.status, SignatureV3Status.ready);
      expect(opens, 2);
      expect(cloud.commits, 1);
    } finally {
      c.dispose();
    }
  });
  test(
    'closing during asynchronous connection closes transport and never syncs',
    () async {
      final store = MemoryStore(account), cloud = MemoryCloud();
      final opening = Completer<SignatureV3Transport>();
      final c = SignatureV3Controller(
        store: store,
        sessionActive: () => true,
        openCloud: (_) => opening.future,
      );
      store.edit({'A': image});
      final pending = c.syncNow();
      c.dispose();
      opening.complete(cloud);
      await pending;
      expect(cloud.commits, 0);
    },
  );
  test(
    'controller refreshes local generation when cloud data arrives',
    () async {
      final store = MemoryStore(account),
          other = MemoryStore(account),
          cloud = MemoryCloud();
      other.edit({'A': image});
      await SignatureV3Sync(
        store: other,
        transport: cloud,
        active: () => true,
      ).synchronize();
      final c = SignatureV3Controller(
        store: store,
        sessionActive: () => true,
        openCloud: (_) async => cloud,
      );
      try {
        await c.syncNow();
        expect(c.localGeneration, 1);
        expect(store.value.snapshot.count, 1);
        await c.syncNow();
        expect(c.localGeneration, 1);
      } finally {
        c.dispose();
      }
    },
  );

  test(
    'local commit immediately notifies other consumers, including offline',
    () async {
      final store = MemoryStore(account);
      final c = SignatureV3Controller(
        store: store,
        sessionActive: () => true,
        openCloud: (_) async => throw StateError('offline'),
        debounce: const Duration(days: 1),
      );
      try {
        await c.syncNow();
        expect(c.status, SignatureV3Status.offline);
        store.edit({'A': image});
        c.localTemplatesChanged();
        expect(c.localGeneration, 1);
        expect(c.status, SignatureV3Status.syncing);
        await c.syncNow();
        expect(c.status, SignatureV3Status.offline);
        expect(store.value.snapshot.count, 1);
      } finally {
        c.dispose();
      }
    },
  );

  test(
    'in-flight local change does not report ready before follow-up',
    () async {
      final store = MemoryStore(account), cloud = MemoryCloud();
      final c = SignatureV3Controller(
        store: store,
        sessionActive: () => true,
        openCloud: (_) async => cloud,
        debounce: const Duration(days: 1),
      );
      try {
        store.edit({'A': image});
        cloud.afterCommit = () {
          cloud.afterCommit = null;
          store.edit({});
          c.localTemplatesChanged();
        };
        await c.syncNow();
        expect(c.status, SignatureV3Status.syncing);
        expect(store.value.snapshot.count, 0);
        expect(cloud.commits, 1);
        await c.syncNow();
        expect(c.status, SignatureV3Status.ready);
        expect(cloud.commits, 2);
      } finally {
        c.dispose();
      }
    },
  );

  test(
    'engine detects a surviving edit even without an explicit UI notification',
    () async {
      final store = MemoryStore(account), cloud = MemoryCloud();
      final c = SignatureV3Controller(
        store: store,
        sessionActive: () => true,
        openCloud: (_) async => cloud,
        debounce: const Duration(days: 1),
      );
      try {
        store.edit({'A': image});
        cloud.afterCommit = () {
          cloud.afterCommit = null;
          store.edit({});
        };
        await c.syncNow();
        expect(c.status, SignatureV3Status.syncing);
        await c.syncNow();
        expect(c.status, SignatureV3Status.ready);
        expect(cloud.commits, 2);
      } finally {
        c.dispose();
      }
    },
  );
}
