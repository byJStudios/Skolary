import 'sync_storage.dart';

SyncStorage createSyncStorage() => _UnavailableSyncStorage();

/// No cloud import or merge can succeed without verified durable recovery
/// storage. The web adapter is intentionally not implemented here.
class _UnavailableSyncStorage implements SyncStorage {
  @override
  Future<String?> readBase(String scope) async => null;

  @override
  Future<void> writeBase(String scope, List<int> bytes) async =>
      throw const SyncStorageUnavailable();

  @override
  Future<String> writeBackup(
    String scope,
    String prefix,
    List<int> bytes,
  ) async => throw const SyncStorageUnavailable();
}
