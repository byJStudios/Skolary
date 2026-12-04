import 'dart:convert';

import 'browser_storage_status_stub.dart'
    if (dart.library.js_interop) 'browser_storage_status_web.dart'
    as platform;

enum BrowserStorageOutcome { granted, denied, unsupported, error }

class BrowserStorageStatus {
  const BrowserStorageStatus({
    required this.persisted,
    required this.canRequest,
    required this.online,
    this.usageBytes,
    this.quotaBytes,
    this.outcome,
  });

  final bool? persisted;
  final bool canRequest;
  final bool online;
  final int? usageBytes;
  final int? quotaBytes;
  final BrowserStorageOutcome? outcome;

  factory BrowserStorageStatus.parse(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> ||
        (value['persisted'] != null && value['persisted'] is! bool) ||
        value['canRequest'] is! bool ||
        value['online'] is! bool) {
      throw const FormatException('Invalid browser storage status.');
    }
    int? bytes(String key) {
      final number = value[key];
      if (number == null) return null;
      if (number is! int || number < 0 || (key == 'quota' && number == 0)) {
        throw const FormatException('Invalid browser storage estimate.');
      }
      return number;
    }

    final rawOutcome = value['outcome'];
    final outcome = rawOutcome == null
        ? null
        : BrowserStorageOutcome.values.byName(rawOutcome as String);
    return BrowserStorageStatus(
      persisted: value['persisted'] as bool?,
      canRequest: value['canRequest'] as bool,
      online: value['online'] as bool,
      usageBytes: bytes('usage'),
      quotaBytes: bytes('quota'),
      outcome: outcome,
    );
  }

  static Future<BrowserStorageStatus> inspect() async =>
      BrowserStorageStatus.parse(await platform.inspectStorage());

  static Future<BrowserStorageStatus> requestPersistence() async =>
      BrowserStorageStatus.parse(await platform.requestStorage());
}
