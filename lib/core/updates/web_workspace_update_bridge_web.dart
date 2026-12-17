import 'dart:js_interop';

typedef WebWorkspaceUpdateHandler = Future<bool> Function(
  Future<bool> Function() verify,
  bool Function() handoff,
);

@JS('skolaryWorkspaceUpdateHandler')
external JSFunction? get _current;
@JS('skolaryWorkspaceUpdateHandler')
external set _current(JSFunction? handler);

void Function() bindWebWorkspaceUpdate(WebWorkspaceUpdateHandler handler) {
  JSPromise<JSBoolean> request(JSFunction verify, JSFunction handoff) {
    return handler(
      () async =>
          (await (verify.callAsFunction() as JSPromise<JSBoolean>).toDart)
              .toDart,
      () => (handoff.callAsFunction() as JSBoolean).toDart,
    ).then((value) => value.toJS).toJS;
  }

  final callback = request.toJS;
  _current = callback;
  return () {
    if (_current == callback) _current = null;
  };
}

@JS('skolaryUpdateCheckResult')
external JSFunction? get _checkResult;
@JS('skolaryUpdateCheckResult')
external set _checkResult(JSFunction? callback);

void Function() bindWebUpdateCheckResult(void Function(bool) handler) {
  void report(JSBoolean ok) => handler(ok.toDart);
  final callback = report.toJS;
  _checkResult = callback;
  return () {
    if (_checkResult == callback) _checkResult = null;
  };
}
