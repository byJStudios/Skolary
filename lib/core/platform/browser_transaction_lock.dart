import 'browser_transaction_lock_stub.dart'
    if (dart.library.js_interop) 'browser_transaction_lock_web.dart'
    as platform;

/// Native stores retain their existing in-process queues. Browser operations
/// also require an origin-wide exclusive Web Lock, released only when the
/// complete asynchronous transaction has settled.
Future<T> withBrowserTransactionLock<T>(
  String name,
  Future<T> Function() work,
) => platform.withBrowserTransactionLock(name, work);

// FlutterSecureStorageWeb shares its encryption key across all records.
const browserSecureStorageLock = 'skolary-secure-storage-v1';

/// A storage event carries only invalidation; consumers re-read through the
/// transaction lock. No signature content is sent through a message channel.
void Function() watchBrowserStorageRecord(
  String key,
  void Function() changed,
) => platform.watchBrowserStorageRecord(key, changed);
