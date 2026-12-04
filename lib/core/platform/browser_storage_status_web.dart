import 'dart:js_interop';

@JS('skolaryStorageStatus.inspect')
external JSPromise<JSString> _inspect();

@JS('skolaryStorageStatus.request')
external JSPromise<JSString> _request();

Future<String> inspectStorage() async => (await _inspect().toDart).toDart;
Future<String> requestStorage() async => (await _request().toDart).toDart;
