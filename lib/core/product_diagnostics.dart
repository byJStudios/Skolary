/// Closed schema shared with scripts/product-analytics.mjs. Never forward
/// platform maps, user agents, paths or arbitrary exception strings.
const diagnosticFields = {
  'manufacturer',
  'product',
  'os',
  'api',
  'architecture',
  'cpu',
  'gpu',
  'ramMiB',
  'screenWidth',
  'screenHeight',
  'width',
  'height',
  'scale100',
  'hz',
  'posture',
  'browserMajor',
  'cores',
  'touch',
  'worker',
  'version',
};

bool validDiagnostic(String key, Object? value) {
  if (!diagnosticFields.contains(key)) return false;
  if (const {
    'manufacturer',
    'product',
    'os',
    'architecture',
    'cpu',
    'gpu',
    'version',
  }.contains(key)) {
    return value is String &&
        value.trim() == value &&
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ._()+/-]{0,79}$').hasMatch(value);
  }
  if (key == 'posture') return value == 'flat' || value == 'halfOpened';
  if (key == 'touch' || key == 'worker') return value is bool;
  return value is int && value > 0 && value <= 1048576;
}

Map<String, Object> decodeDiagnostics(Object? raw) {
  if (raw is! Map ||
      raw.isEmpty ||
      raw.entries.any(
        (e) => e.key is! String || !validDiagnostic(e.key as String, e.value),
      )) {
    throw const FormatException('Invalid diagnostics');
  }
  return Map<String, Object>.unmodifiable(raw.cast<String, Object>());
}
