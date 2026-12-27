import 'dart:js_interop';

@JS('navigator.locks.request')
external JSPromise<JSAny?> _request(String name, JSFunction callback);
Future<void> withOtaLock(Future<void> Function() work) async {
  await _request(
    'skolary-post-update',
    ((JSAny? lock) => work().toJS).toJS,
  ).toDart;
}
