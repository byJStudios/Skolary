import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/profile_photo.dart';
import 'package:schul_manager_2/core/storage/profile_photo_store.dart';
import 'package:schul_manager_2/core/updates/profile_update_activity.dart';
import 'package:schul_manager_2/core/updates/update_activity_gate.dart';
import 'package:schul_manager_2/core/updates/update_pause_lease.dart';
import 'package:schul_manager_2/core/user_profile.dart';
import 'package:schul_manager_2/features/excuses/signature_sync_controller.dart';
import 'package:schul_manager_2/features/excuses/signature_cloud_sync.dart';
import 'package:schul_manager_2/features/excuses/signature_vault.dart';
import 'package:schul_manager_2/domain/signature_cloud_protocol.dart';

import 'v082_signature_vault_codec_test.dart' show fixturePng;

class DelayedPhotoStore implements ProfilePhotoStore {
  final values = <String, Uint8List>{};
  Completer<void>? nextWrite;

  @override
  Future<Uint8List?> read(String key) async => values[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    final gate = nextWrite;
    nextWrite = null;
    if (gate != null) await gate.future;
    values[key] = bytes;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const first = MicrosoftUser(
    id: 'fixture-user',
    tenantId: 'tenant-a',
    email: 'a@example.invalid',
    displayName: 'A',
  );
  const second = MicrosoftUser(
    id: 'fixture-user',
    tenantId: 'tenant-b',
    email: 'b@example.invalid',
    displayName: 'B',
  );
  const edited = LocalUserProfile(
    displayName: 'Edited',
    biography: 'Fixture biography',
    country: 'LU',
  );
  late Uint8List image;
  setUpAll(() async {
    image = await fixturePng(40);
  });
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'avatar and profile edit drain together across repository instances',
    () async {
      final backing = DelayedPhotoStore();
      final photos = ProfilePhotoRepository(store: backing);
      final profiles = UserProfileRepository();
      final gate = Completer<void>();
      backing.nextWrite = gate;
      final saving = ProfileUpdateActivity.run(first, () async {
        await photos.save(first, image);
        await profiles.save(first, edited);
      });
      final pause = ProfileUpdateActivity.pauseForUpdate(first)!;
      try {
        expect(pause.quiescent, isFalse);
        await expectLater(
          UserProfileRepository().save(
            first,
            const LocalUserProfile(displayName: 'Blocked'),
          ),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        await expectLater(
          photos.remove(first),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        await profiles.save(
          second,
          const LocalUserProfile(displayName: 'Other'),
        );
        await photos.save(second, image);
        gate.complete();
        await saving;
        await pause.drained;
        expect(pause.quiescent, isTrue);
      } finally {
        pause.release();
      }
      final profile = await profiles.load(first);
      expect(profile.displayName, 'Edited');
      expect(profile.biography, 'Fixture biography');
      expect(profile.country, 'LU');
      expect(await photos.load(first), image);
      expect((await profiles.load(second)).displayName, 'Other');
    },
  );

  test(
    'failed avatar write does not qualify as a drained successful edit',
    () async {
      final backing = DelayedPhotoStore();
      final photos = ProfilePhotoRepository(store: backing);
      final profiles = UserProfileRepository();
      final gate = Completer<void>();
      backing.nextWrite = gate;
      final saving = ProfileUpdateActivity.run(first, () async {
        await photos.save(first, image);
        await profiles.save(first, edited);
      });
      final group = UpdatePauseGroup.tryAcquire([
        () => ProfileUpdateActivity.pauseForUpdate(first),
      ])!;
      final observed = expectLater(saving, throwsStateError);
      gate.completeError(StateError('fixture disk failure'));
      await observed;
      expect(await group.waitUntilReady(stillSafe: () => true), isFalse);
      expect((await profiles.load(first)).displayName, 'A');
      expect(await photos.load(first), isNull);
      await profiles.save(first, edited);
      expect((await profiles.load(first)).displayName, 'Edited');
    },
  );

  test(
    'legacy vault pause drains record save and preserves unrelated generations',
    () async {
      const store = FlutterSecureStorage();
      const vault = JStudiosSignatureVault('fixture-v2');
      const other = JStudiosSignatureVault('fixture-other');
      await store.write(
        key: 'jstudios.signature.index.fixture-v2',
        value: 'legacy-fixture',
      );
      await store.write(
        key: 'jstudios.signature.v3.record.fixture-v2',
        value: 'v3-fixture',
      );
      final pending = vault.register(image);
      final pause = vault.pauseForUpdate()!;
      try {
        await expectLater(
          vault.delete('Unterschrift 1'),
          throwsA(isA<UpdatePreparationInProgress>()),
        );
        await other.register(image);
        await pending;
        await pause.drained;
        expect(pause.quiescent, isTrue);
      } finally {
        pause.release();
      }
      expect(await vault.read('Unterschrift 1'), image);
      expect(await other.labels(), ['Unterschrift 1']);
      expect(
        await store.read(key: 'jstudios.signature.index.fixture-v2'),
        'legacy-fixture',
      );
      expect(
        await store.read(key: 'jstudios.signature.v3.record.fixture-v2'),
        'v3-fixture',
      );
    },
  );

  test('legacy controller drains a connection and blocks another connect or disconnect', () async {
    const vault = JStudiosSignatureVault('fixture-controller');
    final opening = Completer<SignatureCloudTransport>();
    var opens = 0;
    final controller = SignatureSyncController(
      vault: vault,
      sessionActive: () => true,
      openCloud: (_, _) {
        opens++;
        return opening.future;
      },
    );
    try {
      await vault.rememberPassword('synthetic-fixture-only');
      final pending = controller.connect(
        'synthetic-fixture-only',
        remember: true,
        interactive: false,
        allowCreate: false,
      );
      final pause = controller.pauseForUpdate()!;
      expect(pause.quiescent, isFalse);
      await controller.disconnect();
      await controller.connect(
        'synthetic-fixture-only',
        remember: false,
        interactive: false,
        allowCreate: false,
      );
      expect(opens, 1);
      opening.completeError(StateError('fixture offline'));
      await pending;
      await pause.drained;
      expect(pause.quiescent, isTrue);
      expect(controller.status, SignatureSyncStatus.failed);
      expect(await vault.rememberedPassword(), 'synthetic-fixture-only');
      pause.release();
      await controller.disconnect();
      expect(await vault.rememberedPassword(), isNull);
    } finally {
      controller.dispose();
    }
  });

  test('disposing a legacy controller invalidates its reservation', () async {
    final controller = SignatureSyncController(
      vault: const JStudiosSignatureVault('fixture-close'),
      sessionActive: () => true,
      openCloud: (_, _) async => throw StateError('must not open'),
    );
    final pause = controller.pauseForUpdate()!;
    controller.dispose();
    expect(pause.active, isFalse);
    pause.release();
  });
}
