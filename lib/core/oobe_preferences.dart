import 'dart:convert';

import '../shared/design/color_pairs.dart';

/// Completion is not legal acceptance. One versioned preference holds the
/// optional initial design choice; ordinary appearance settings take priority.
final class OobeChoice {
  const OobeChoice({this.preset});
  final int? preset;
  String encode() {
    final p = preset;
    if (p != null && (p < 0 || p >= JStudiosV075ColorPair.presets.length)) {
      throw ArgumentError('Invalid OOBE design.');
    }
    return jsonEncode({'version': 1, 'completed': true, 'preset': p});
  }

  static OobeChoice? decode(String? raw) {
    if (raw == null || raw.length > 256) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic> ||
          value.length != 3 ||
          value['version'] is! int ||
          value['version'] != 1 ||
          value['completed'] != true ||
          !value.containsKey('preset')) {
        return null;
      }
      final p = value['preset'];
      if (p != null &&
          (p is! int || p < 0 || p >= JStudiosV075ColorPair.presets.length)) {
        return null;
      }
      return OobeChoice(preset: p as int?);
    } catch (_) {
      return null;
    }
  }
}
