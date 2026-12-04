import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:schul_manager_2/core/platform/appfolder_capability_probe.dart';

void main() {
  test('only exact appfolder metadata endpoint is requested', () async {
    final client = MockClient((req) async {
      expect(req.method, 'GET');
      expect(req.url, AppFolderCapabilityProbe.endpoint);
      expect(req.url.host, 'graph.microsoft.com');
      expect(req.url.path, '/v1.0/me/drive/special/approot');
      expect(req.headers['authorization'], 'Bearer synthetic');
      expect(req.followRedirects, isFalse);
      return http.Response(jsonEncode({'id': 'synthetic', 'folder': {}}), 200);
    });
    expect(await AppFolderCapabilityProbe(client).check('synthetic'), 200);
  });
  test('permission error produces only status code', () async {
    final client = MockClient(
      (_) async => http.Response('private details', 403),
    );
    expect(await AppFolderCapabilityProbe(client).check('synthetic'), 403);
  });
  test('invalid success body and missing token fail closed', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('{}', 200);
    });
    final probe = AppFolderCapabilityProbe(client);
    await expectLater(probe.check(''), throwsStateError);
    expect(calls, 0);
    await expectLater(probe.check('synthetic'), throwsFormatException);
  });
}
