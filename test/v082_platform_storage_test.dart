import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:schul_manager_2/core/microsoft_user.dart';
import 'package:schul_manager_2/core/profile_photo.dart';
import 'package:schul_manager_2/core/storage/profile_photo_store_native.dart';
import 'package:schul_manager_2/data/school_repository.dart';
import 'package:schul_manager_2/data/storage/school_database_location.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('skolary_storage_test_');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'native profile storage preserves paths and isolates accounts',
    () async {
      final store = NativeProfilePhotoStore(rootDirectory: root.path);
      final photos = ProfilePhotoRepository(store: store);
      const one = MicrosoftUser(
        id: 'one',
        tenantId: 'synthetic-tenant',
        email: 'one@example.invalid',
        displayName: 'One',
      );
      const two = MicrosoftUser(
        id: 'two',
        tenantId: 'synthetic-tenant',
        email: 'two@example.invalid',
        displayName: 'Two',
      );
      final bytes = Uint8List.fromList([1, 2, 3]);
      await photos.save(one, bytes);
      expect(await photos.load(one), bytes);
      expect(await photos.load(two), isNull);
      expect(
        await File(
          path.join(
            root.path,
            'JStudios',
            'ProfilePhotos',
            photos.fileName(one),
          ),
        ).exists(),
        isTrue,
      );
      await photos.save(one, Uint8List.fromList([4, 5]));
      expect(await photos.load(one), [4, 5]);
      await photos.remove(one);
      expect(await photos.load(one), isNull);
      await expectLater(store.read('../escape.jpg'), throwsArgumentError);
    },
  );

  test(
    'database adapter preserves the native scoped path and injected factory',
    () async {
      final name = JStudiosSchoolRepository.scopedFileName('tenant', 'user');
      final factory = ffi.databaseFactoryFfiNoIsolate;
      final result = await resolveSchoolDatabaseLocation(
        fileName: name,
        rootDirectory: root.path,
        factory: factory,
      );
      expect(result.$1, same(factory));
      expect(result.$3, isFalse);
      expect(
        result.$2,
        path.normalize(
          path.absolute(path.join(root.path, 'jstudios_school_records', name)),
        ),
      );
      expect(await Directory(path.dirname(result.$2)).exists(), isTrue);
    },
  );

  test('synthetic browser factory cannot be installed on native platform', () {
    expect(
      () => configureSyntheticBrowserDatabase(
        factory: ffi.databaseFactoryFfiNoIsolate,
        allowedFileName: JStudiosSchoolRepository.scopedFileName(
          'synthetic',
          'preview',
        ),
      ),
      throwsUnsupportedError,
    );
  });

  test('private browser database registration is unavailable natively', () {
    expect(
      () => configurePrivateBrowserDatabase(
        factory: ffi.databaseFactoryFfiNoIsolate,
        allowedFileName: JStudiosSchoolRepository.scopedFileName(
          'synthetic',
          'private',
        ),
      ),
      throwsUnsupportedError,
    );
  });
}
