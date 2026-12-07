Future<T> withBrowserTransactionLock<T>(
  String name,
  Future<T> Function() work,
) async => work();

void Function() watchBrowserStorageRecord(
  String key,
  void Function() changed,
) => () {};
