import 'package:flutter/services.dart';

/// Native builds own the root asset namespace. The dedicated PWA entry uses
/// Skolary as a package dependency. Resolve only the declared exact asset and
/// reject ambiguity; never silently load a different file.
String resolveSkolaryAssetKey(String asset, Iterable<String> available) {
  if (!asset.startsWith('assets/') ||
      asset.contains('..') ||
      asset.contains('\\')) {
    throw ArgumentError('Invalid Skolary asset key.');
  }
  final packaged = 'packages/schul_manager_2/$asset';
  final matches = available
      .where((key) => key == asset || key == packaged)
      .toList();
  if (matches.length != 1) {
    throw StateError('Skolary asset missing or ambiguous.');
  }
  return matches.single;
}

Future<ByteData> loadSkolaryAsset(String asset, {AssetBundle? bundle}) async {
  final source = bundle ?? rootBundle;
  final manifest = await AssetManifest.loadFromAssetBundle(source);
  return source.load(resolveSkolaryAssetKey(asset, manifest.listAssets()));
}
