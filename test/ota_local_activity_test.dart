import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/updates/update_activity_gate.dart';
import 'package:schul_manager_2/core/updates/update_pause_lease.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/features/excuses/signature_v3_store.dart';

import 'v082_signature_vault_codec_test.dart' show fixturePng;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List image;
  setUpAll(() async {
    ffi.sqfliteFfiInit();
    image = await fixturePng(40);
  });

  test('active local operation can finish nested writes but no independent work starts', () async {
    final gate = UpdateActivityGate();
    final ready = Completer<void>();
    final values = <int>[];
    final pending = gate.run(() async {
      values.add(1);
      await ready.future;
      await gate.run(() async {
        values.add(2);
      });
      values.add(3);
    });
    final lease = gate.tryPause()!;
    expect(lease.quiescent, isFalse);
    await expectLater(
      gate.run(() async {
        values.add(99);
      }),
      throwsA(isA<UpdatePreparationInProgress>()),
    );
    ready.complete();
    await pending;
    await lease.drained;
    expect(values, [1, 2, 3]);
    expect(lease.quiescent, isTrue);
    lease.release();
    await gate.run(() async {
      values.add(4);
    });
    expect(values, [1, 2, 3, 4]);
  });

  test(
    'a completed operation zone cannot start new work while paused',
    () async {
      final gate = UpdateActivityGate();
      late Future<int> Function() stale;
      await gate.run(() async {
        stale = Zone.current.bindCallback(() => gate.run(() async => 1));
      });
      final lease = gate.tryPause()!;
      try {
        await expectLater(stale(), throwsA(isA<UpdatePreparationInProgress>()));
        expect(lease.quiescent, isTrue);
      } finally {
        lease.release();
      }
    },
  );

  test('a failed in-flight write invalidates preparation', () async {
    final gate = UpdateActivityGate();
    final finish = Completer<void>();
    final pending = gate.run(() async {
      await finish.future;
      throw StateError('write failed');
    });
    final group = UpdatePauseGroup.tryAcquire([gate.tryPause])!;
    final observed = expectLater(pending, throwsStateError);
    finish.complete();
    await observed;
    expect(await group.waitUntilReady(stillSafe: () => true), isFalse);
    expect(gate.paused, isFalse);
    expect(await gate.run(() async => 42), 42);
  });

  test(
    'account registry isolates reservations and cleans up old scopes',
    () async {
      final registry = ScopedUpdateActivity();
      final lease = registry.tryPause('a')!;
      await expectLater(
        registry.run('a', () async => 1),
        throwsA(isA<UpdatePreparationInProgress>()),
      );
      expect(await registry.run('b', () async => 2), 2);
      lease.release();
      expect(await registry.run('a', () async => 3), 3);
      final next = registry.tryPause('a')!;
      lease.release();
      expect(next.active, isTrue);
      next.release();
    },
  );

  test('actual SQLite account pool drains opens and concurrent writes across leases', () async {
    final directory = await Directory.systemTemp.createTemp(
      'skolary-update-db-',
    );
    final opened = <JStudiosSchoolRepository>[];
    Future<JStudiosSchoolRepository> open(String user) async {
      final repo = await JStudiosSchoolRepository.open(
        tenantId: 'fixture-tenant',
        userId: user,
        rootDirectory: directory.path,
        factory: ffi.databaseFactoryFfi,
      );
      opened.add(repo);
      return repo;
    }

    try {
      final opening = open('a');
      final openPause = JStudiosSchoolRepository.pauseForUpdate(
        'fixture-tenant',
        'a',
      )!;
      final first = await opening;
      await openPause.drained;
      expect(openPause.quiescent, isTrue);
      await expectLater(
        first.share(),
        throwsA(isA<UpdatePreparationInProgress>()),
      );
      openPause.release();
      final second = await first.share();
      opened.add(second);
      final a = first.addSubject('Mathematics');
      final b = second.addSubject('Computer Science');
      final pause = JStudiosSchoolRepository.pauseForUpdate(
        'fixture-tenant',
        'a',
      )!;
      try {
        await expectLater(
          first.addSubject('Blocked'),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        await expectLater(
          open('a'),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        final other = await open('b');
        await other.addSubject('Other account');
        await Future.wait([a, b]);
        await pause.drained;
        expect(pause.quiescent, isTrue);
      } finally {
        pause.release();
      }
      expect((await first.subjects()).map((s) => s.name).toSet(), {
        'Mathematics',
        'Computer Science',
      });
      await first.close();
      await second.close();
      final reopened = await open('a');
      expect((await reopened.subjects()).length, 2);
    } finally {
      for (final repo in opened.reversed) {
        await repo.close();
      }
      await directory.delete(recursive: true);
    }
  });

  test('all three OLED preference writes finish before preparation', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = SharedPreferencesAsync();
    final settings = AppSettingsController(
      storageScope: 'fixture-update',
      preferences: prefs,
    );
    try {
      final pending = settings.applyOledPreset(2);
      final lease = settings.pauseForUpdate()!;
      try {
        await expectLater(
          settings.setLanguage('en'),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        await pending;
        await lease.drained;
        expect(lease.quiescent, isTrue);
        expect(
          await prefs.getInt(
            'schoolmanager.v02.fixture-update.oledPresetIndex',
          ),
          2,
        );
        expect(
          await prefs.getInt('schoolmanager.v02.fixture-update.oledGlassArgb'),
          settings.oledGlassColor.toARGB32(),
        );
        expect(
          await prefs.getInt('schoolmanager.v02.fixture-update.oledAccentArgb'),
          settings.oledAccentColor.toARGB32(),
        );
        expect(settings.language, 'system');
      } finally {
        lease.release();
      }
      final adoption = settings.adoptInitialLanguage('tr');
      final second = settings.pauseForUpdate()!;
      try {
        await adoption;
        await second.drained;
        expect(second.quiescent, isTrue);
        expect(
          await prefs.getString('schoolmanager.v02.fixture-update.language'),
          'tr',
        );
      } finally {
        second.release();
      }
      await settings.setLanguage('de');
      expect(settings.language, 'de');
    } finally {
      settings.dispose();
    }
  });

  test(
    'signature secure-storage queue drains and keeps account data isolated',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const store = JStudiosSignatureV3Store('fixture-tenant_fixture-user');
      const other = JStudiosSignatureV3Store('fixture-tenant_other-user');
      final pending = store.register(image);
      final lease = store.pauseForUpdate()!;
      try {
        await expectLater(
          store.register(image),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        await other.register(image);
        await pending;
        await lease.drained;
        expect(lease.quiescent, isTrue);
      } finally {
        lease.release();
      }
      expect(await store.labels(), ['Unterschrift 1']);
      expect(await store.readSignature('Unterschrift 1'), image);
      expect(await other.labels(), ['Unterschrift 1']);
    },
  );
}
