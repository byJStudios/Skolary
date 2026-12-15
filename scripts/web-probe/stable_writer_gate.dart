import 'package:schul_manager_2/core/app_version.dart';

void main() {
  const tenant = '00000000-0000-0000-0000-000000000001';
  const user = '00000000-0000-0000-0000-000000000002';
  const stable = bool.fromEnvironment('EXPECT_STABLE_WRITER');
  const synthetic = bool.fromEnvironment('EXPECT_SYNTHETIC_WRITER');
  void check(bool actual, bool expected, String label) {
    if (actual != expected) throw StateError('Writer gate: $label');
  }

  check(
    JStudiosAppVersion.permitsStableWebWriter(tenant, user),
    stable,
    'stable valid',
  );
  check(
    JStudiosAppVersion.permitsStableWebWriter(tenant, 'invalid'),
    false,
    'invalid identity',
  );
  check(
    JStudiosAppVersion.permitsStableWebWriter(
      tenant,
      '00000000-0000-0000-0000-000000000000',
    ),
    false,
    'zero identity',
  );
  check(
    JStudiosAppVersion.permitsStableWebWriter(
      'synthetic-tenant-probe',
      'synthetic-app-integration',
    ),
    false,
    'synthetic excluded from stable',
  );
  check(
    JStudiosAppVersion.permitsSyntheticWebWriter(
      'synthetic-tenant-probe',
      'synthetic-app-integration',
    ),
    synthetic,
    'synthetic identity',
  );
  check(
    JStudiosAppVersion.permitsSyntheticWebWriter(tenant, user),
    false,
    'real-shaped identity excluded from synthetic',
  );
  // CLI probe success marker.
  // ignore: avoid_print
  print('STABLE_WRITER_GATE_OK');
}
