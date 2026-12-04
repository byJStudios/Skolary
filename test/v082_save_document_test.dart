import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/save_document.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('de.julian.schulmanager/save_document');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bytes = Uint8List.fromList([0, 1, 2, 255]);
  final calls = <MethodCall>[];
  String? selection;
  bool active = true;
  bool failWrite = false;
  bool invalidateOnChoose = false;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    selection = 'fixture-token';
    active = true;
    failWrite = false;
    invalidateOnChoose = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'choose':
          if (invalidateOnChoose) active = false;
          return selection;
        case 'write':
          if (failWrite) throw PlatformException(code: 'WRITE');
          return true;
        case 'discard':
          return null;
        default:
          throw MissingPluginException();
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<bool> save({String name = 'Skolary_fixture.zip'}) => saveDocument(
    bytes: bytes,
    name: name,
    mimeType: 'application/zip',
    extension: 'zip',
    label: 'ZIP',
    stillAllowed: () => active,
  );

  test(
    'Android chooses document then writes exact bytes and releases token',
    () async {
      expect(await save(), isTrue);
      expect(calls.map((c) => c.method), ['choose', 'write', 'discard']);
      expect(calls.first.arguments, {
        'name': 'Skolary_fixture.zip',
        'mime': 'application/zip',
      });
      expect(calls[1].arguments['token'], 'fixture-token');
      expect(calls[1].arguments['bytes'], orderedEquals(bytes));
      expect(calls[2].arguments, {'token': 'fixture-token'});
    },
  );

  test('picker cancellation never writes', () async {
    selection = null;
    expect(await save(), isFalse);
    expect(calls.map((c) => c.method), ['choose']);
  });

  test('session change during picker discards without writing', () async {
    invalidateOnChoose = true;
    expect(await save(), isFalse);
    expect(calls.map((c) => c.method), ['choose', 'discard']);
  });

  test('inactive session cannot open picker', () async {
    active = false;
    expect(await save(), isFalse);
    expect(calls, isEmpty);
  });

  test('write failure is not reported as success', () async {
    failWrite = true;
    await expectLater(save(), throwsA(isA<PlatformException>()));
    expect(calls.map((c) => c.method), ['choose', 'write', 'discard']);
  });

  test('invalid filename rejected before picker', () async {
    await expectLater(save(name: '../fixture.zip'), throwsArgumentError);
    expect(calls, isEmpty);
  });
}
