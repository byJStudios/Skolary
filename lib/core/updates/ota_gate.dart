// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:convert';

import 'ota_manifest.dart';

/// Contract: an implementation must atomically compare the stored value with
/// [expected] and replace it. A failed write must never authorize an update.
/// The adapter and its persistence guarantees are platform integration work.
abstract interface class OtaWatermarkStore {
  Future<String?> read(OtaChannel channel);
  Future<bool> compareAndSet(OtaChannel channel, String? expected, String next);
}

/// Cache only the signed envelope, never a trusted boolean or download token.
/// Implementations must not replace a newer high-water mark with cached data.
abstract interface class OtaDailyCatalogStore {
  Future<String?> readDailyCatalog(OtaChannel channel, String day);
  Future<void> rememberDailyCatalog(
    OtaWatermark mark,
    String day,
    String envelope,
  );
}

String otaLocalDay(DateTime time) {
  final local = time.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

String encodeOtaWatermark(OtaWatermark value) {
  if (value.sequence < 1 ||
      value.sequence > 2147483647 ||
      value.build < 1 ||
      value.build > 2100000000 ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(value.fingerprint)) {
    throw const FormatException('Invalid update watermark');
  }
  return jsonEncode({
    'format': 'skolary-ota-watermark-v1',
    'channel': value.channel.name,
    'sequence': value.sequence,
    'build': value.build,
    'fingerprint': value.fingerprint,
  });
}

OtaWatermark decodeOtaWatermark(String raw, OtaChannel channel) {
  if (raw.length > 512) {
    throw const FormatException('Oversized update watermark');
  }
  final object = jsonDecode(raw);
  if (object is! Map<String, dynamic> ||
      object.length != 5 ||
      object['format'] != 'skolary-ota-watermark-v1' ||
      object['channel'] != channel.name ||
      object['sequence'] is! int ||
      object['build'] is! int ||
      object['fingerprint'] is! String ||
      jsonEncode(object) != raw) {
    throw const FormatException('Invalid update watermark');
  }
  final value = OtaWatermark(
    channel,
    object['sequence'] as int,
    object['build'] as int,
    object['fingerprint'] as String,
  );
  encodeOtaWatermark(value);
  return value;
}

/// Verifies before evaluating and persists a high-water mark before returning
/// an offer. Concurrent refreshes must re-evaluate against the winning write.
/// This does not fetch manifests, install artifacts or change app state.
class OtaGate {
  OtaGate(this.trust, this.store);
  final OtaTrust trust;
  final OtaWatermarkStore store;

  Future<OtaDecision> evaluate(
    String envelope, {
    required DateTime now,
    required OtaPlatform platform,
    required OtaArchitecture architecture,
    required int installedBuild,
    required String installedVersion,
  }) async {
    final manifest = await OtaManifest.verify(envelope, trust, now);
    for (var attempt = 0; attempt < 8; attempt++) {
      final raw = await store.read(trust.channel);
      final previous = raw == null
          ? null
          : decodeOtaWatermark(raw, trust.channel);
      final decision = OtaDecision.assess(
        manifest,
        channel: trust.channel,
        platform: platform,
        architecture: architecture,
        installedBuild: installedBuild,
        installedVersion: installedVersion,
        previous: previous,
      );
      final mark = decision.watermark;
      if (mark == null) return decision;
      final next = encodeOtaWatermark(mark);
      // Even if unchanged, compare-and-set is needed to rule out an
      // intervening higher sequence from another refresh.
      if (await store.compareAndSet(trust.channel, raw, next)) return decision;
    }
    throw StateError('Concurrent release checks did not settle');
  }
}
