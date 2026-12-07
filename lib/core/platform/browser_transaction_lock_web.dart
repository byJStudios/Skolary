import 'dart:js_interop';

@JS('isSecureContext')
external JSBoolean get _secureContext;

@JS('navigator.locks')
external _LockManager? get _locks;

@JS('window')
external _Window get _window;

extension type _Window(JSObject _) implements JSObject {
  external void addEventListener(JSString name, JSFunction callback);
  external void removeEventListener(JSString name, JSFunction callback);
}

extension type _StorageEvent(JSObject _) implements JSObject {
  external JSString? get key;
}

void Function() watchBrowserStorageRecord(String key, void Function() changed) {
  final listener = ((_StorageEvent event) {
    if (event.key?.toDart == key) changed();
  }).toJS;
  _window.addEventListener('storage'.toJS, listener);
  return () => _window.removeEventListener('storage'.toJS, listener);
}

extension type _LockManager(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(JSString name, JSFunction callback);
}

/// No localStorage mutex or timeout-based stealing: the browser owns the
/// exclusive lease, including release when a document is destroyed.
Future<T> withBrowserTransactionLock<T>(
  String name,
  Future<T> Function() work,
) async {
  final locks = _locks;
  if (!_secureContext.toDart || locks == null) {
    throw UnsupportedError('Secure browser transaction required.');
  }
  late T result;
  Object? failure;
  StackTrace? trace;
  var entered = false;

  Future<JSAny?> execute() async {
    entered = true;
    try {
      result = await work();
    } catch (error, stack) {
      failure = error;
      trace = stack;
    }
    return null;
  }

  await locks
      .request(
        name.toJS,
        ((JSAny? lock) {
          if (lock == null) throw StateError('Browser lock unavailable.');
          return execute().toJS;
        }).toJS,
      )
      .toDart;
  if (!entered) throw StateError('Browser transaction not admitted.');
  if (failure != null) Error.throwWithStackTrace(failure!, trace!);
  return result;
}
