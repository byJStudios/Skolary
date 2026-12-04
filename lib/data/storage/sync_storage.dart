/// Private merge-base and recovery storage. Remote snapshot protocol is not
/// part of this adapter; writes must complete and be verified before success.
abstract interface class SyncStorage {
  Future<String?> readBase(String scope);
  Future<void> writeBase(String scope, List<int> bytes);
  Future<String> writeBackup(String scope, String prefix, List<int> bytes);
}

class SyncStorageUnavailable implements Exception {
  const SyncStorageUnavailable();
}

/// Durable write-ahead intent. No implicit replacement or expiry.
abstract interface class SyncPendingWriteStorage {
  Future<String?> readPendingWrite(String scope);
  Future<void> preparePendingWrite(String scope, List<int> bytes);
  Future<void> clearPendingWrite(String scope, String expected);
}
