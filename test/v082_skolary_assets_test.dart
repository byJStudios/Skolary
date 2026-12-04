import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/skolary_assets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const asset = 'assets/legal/release_bundle.json';
  const packaged = 'packages/schul_manager_2/$asset';
  test('native and package entries resolve exact manifest keys', () {
    expect(resolveSkolaryAssetKey(asset, [asset]), asset);
    expect(resolveSkolaryAssetKey(asset, [packaged]), packaged);
  });
  test('missing, ambiguous and unrelated package entries fail closed', () {
    expect(() => resolveSkolaryAssetKey(asset, []), throwsStateError);
    expect(
      () => resolveSkolaryAssetKey(asset, [asset, packaged]),
      throwsStateError,
    );
    expect(
      () => resolveSkolaryAssetKey(asset, ['packages/other/$asset']),
      throwsStateError,
    );
    expect(() => resolveSkolaryAssetKey('../secret', []), throwsArgumentError);
  });
  test(
    'native font and legal README resolve from actual bundled assets',
    () async {
      final font = await loadSkolaryAsset(
        'assets/pdf_fonts/NotoSans-Regular.ttf',
      );
      final readme = await loadSkolaryAsset('assets/legal/README.txt');
      expect(font.lengthInBytes, greaterThan(100000));
      expect(readme.lengthInBytes, greaterThan(50));
    },
  );
}
