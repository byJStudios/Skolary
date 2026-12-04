import 'dart:convert';

import 'package:http/http.dart' as http;

/// Metadata only. No listing, uploading, downloading or modifying files.
/// Microsoft may provision the app folder on the first successful GET.
class AppFolderCapabilityProbe {
  AppFolderCapabilityProbe(this.client);
  final http.Client client;
  static final endpoint = Uri.https(
    'graph.microsoft.com',
    '/v1.0/me/drive/special/approot',
    {'\$select': 'id,folder,specialFolder'},
  );

  Future<int> check(String token) async {
    if (token.isEmpty) throw StateError('Missing authorization');
    final request = http.Request('GET', endpoint)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json';
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      // No response body or Microsoft error text is surfaced.
      await response.stream.drain<void>().timeout(const Duration(seconds: 20));
      return response.statusCode;
    }
    final bytes = await response.stream
        .timeout(const Duration(seconds: 20))
        .fold<List<int>>([], (all, chunk) {
          if (all.length + chunk.length > 65536) {
            throw const FormatException('Unexpected metadata size');
          }
          return all..addAll(chunk);
        });
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic> ||
        data['id'] is! String ||
        (data['id'] as String).isEmpty ||
        data['folder'] is! Map) {
      throw const FormatException('Invalid AppFolder metadata');
    }
    return 200;
  }
}
