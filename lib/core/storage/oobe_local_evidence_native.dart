import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

Future<bool> hasNoExistingOobeFiles({
  required String schoolFileName,
  required String profileFileName,
  String? fixtureRoot,
}) async {
  final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
      .firstMatch(schoolFileName)
      ?.group(1);
  if (scope == null ||
      !RegExp(r'^[a-f0-9]{64}\.jpg$').hasMatch(profileFileName)) {
    return false;
  }
  try {
    final root = fixtureRoot ?? (await getApplicationSupportDirectory()).path;
    final rootType = await FileSystemEntity.type(root, followLinks: false);
    if (rootType != FileSystemEntityType.directory) return false;
    Future<bool> absent(String folder, List<String> names) async {
      final type = await FileSystemEntity.type(folder, followLinks: false);
      if (type == FileSystemEntityType.notFound) return true;
      if (type != FileSystemEntityType.directory) return false;
      await for (final entry in Directory(folder).list(followLinks: false)) {
        final name = path.basename(entry.path).toLowerCase();
        if (names.any((candidate) => name.startsWith(candidate))) return false;
      }
      return true;
    }

    if (!await absent(path.join(root, 'jstudios_school_records'), [
      schoolFileName,
      'skolary_revision_v1_$scope.sqlite',
    ])) {
      return false;
    }
    final jstudios = path.join(root, 'JStudios');
    final profileType = await FileSystemEntity.type(
      jstudios,
      followLinks: false,
    );
    if (profileType == FileSystemEntityType.notFound) return true;
    if (profileType != FileSystemEntityType.directory) return false;
    return await absent(path.join(jstudios, 'ProfilePhotos'), [
      profileFileName,
    ]);
  } catch (_) {
    return false;
  }
}
