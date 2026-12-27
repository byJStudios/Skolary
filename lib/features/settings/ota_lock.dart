Future<void> _tail = Future.value();
Future<void> withOtaLock(Future<void> Function() work) {
  final result = _tail.then((_) => work());
  _tail = result.catchError((Object _) {});
  return result;
}
