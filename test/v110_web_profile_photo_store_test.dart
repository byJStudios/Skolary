import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/storage/profile_photo_store_web.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final first =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.jpg';
  final second =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.jpg';
  final image = Uint8List.fromList([255, 216, 1, 2, 255, 217]);

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'photo persists across repository instances and isolates accounts',
    () async {
      await WebProfilePhotoStore().write(first, image);
      expect(await WebProfilePhotoStore().read(first), image);
      expect(await WebProfilePhotoStore().read(second), isNull);
      await WebProfilePhotoStore().write(second, Uint8List.fromList([7]));
      await WebProfilePhotoStore().remove(first);
      expect(await WebProfilePhotoStore().read(first), isNull);
      expect(await WebProfilePhotoStore().read(second), [7]);
    },
  );

  test('replace and reject oversize without losing old value', () async {
    final store = WebProfilePhotoStore();
    await store.write(first, image);
    await expectLater(
      store.write(first, Uint8List(1024 * 1024 + 1)),
      throwsFormatException,
    );
    expect(await store.read(first), image);
    await store.write(first, Uint8List.fromList([9]));
    expect(await WebProfilePhotoStore().read(first), [9]);
  });

  test('reject arbitrary paths and empty images', () async {
    final store = WebProfilePhotoStore();
    await expectLater(store.write('../other', image), throwsArgumentError);
    await expectLater(store.write(first, Uint8List(0)), throwsFormatException);
    expect(await store.read(first), isNull);
  });
}
