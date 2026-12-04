import '../../domain/sync/revision_genesis_anchor.dart';
import '../../domain/sync/sync_revision.dart';
import 'revision_transport.dart';

/// Complete, pinned synthetic inventory. Missing evidence is an exception,
/// not an empty folder. No production Graph adapter is registered.
final class GenesisInventory {
  const GenesisInventory({
    required this.drive,
    required this.root,
    required this.graph,
    required this.manifest,
    required this.legacyPresent,
    required this.unexpected,
    required this.frozen,
  });
  final String drive, root;
  final SyncRevisionGraph graph;
  final String? manifest;
  final bool legacyPresent, unexpected, frozen;
  bool get clean =>
      drive.isNotEmpty &&
      root.isNotEmpty &&
      !legacyPresent &&
      !unexpected &&
      !frozen;
  bool get vacant => clean && manifest == null && graph.ids.isEmpty;
  bool matches(RevisionGenesisAnchor a) =>
      clean && drive == a.drive && root == a.root;
}

/// Exact-name conflict=fail only, not a fictional folder-wide CAS.
/// Implementations must pin drive/root on every call and preserve late files.
abstract interface class SyntheticGenesisCloud implements RevisionTransport {
  Future<GenesisInventory> inventory({Set<String> previouslySeen = const {}});
  Future<void> createGenesisManifest(RevisionGenesisAnchor anchor);
  Future<void> createGenesisFreeze(RevisionGenesisAnchor anchor);
}
