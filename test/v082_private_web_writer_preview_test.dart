import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/app_version.dart';

void main() {
  test(
    'writer compile lane requires all gates and exact synthetic identity',
    () {
      const expected =
          bool.fromEnvironment('SKOLARY_WEB_WRITER_COMPILE_PREVIEW') &&
          bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') &&
          bool.fromEnvironment('SKOLARY_PILOT_WEB') &&
          bool.fromEnvironment('SKOLARY_WEB_SYNC_INSPECTION') &&
          bool.fromEnvironment('SKOLARY_WEB_CLOUD_BACKUP') &&
          bool.fromEnvironment('SKOLARY_WEB_MANUAL_SYNC_REVIEW') &&
          bool.fromEnvironment('SKOLARY_WEB_AUTO_RECEIVE') &&
          bool.fromEnvironment('SKOLARY_WEB_SILENT_RECEIVE') &&
          !(bool.fromEnvironment('SKOLARY_REVISION_ACCOUNT_PREVIEW') &&
              bool.fromEnvironment('SKOLARY_REVISION_STORAGE_PREVIEW') &&
              bool.fromEnvironment('SKOLARY_REVISION_WRITE_PREVIEW')) &&
          !bool.fromEnvironment('SKOLARY_NATIVE_PILOT_INSPECTION');
      expect(JStudiosAppVersion.privateWebWriterCompilePreview, expected);
      expect(
        JStudiosAppVersion.permitsSyntheticWebWriter(
          'synthetic-tenant-probe',
          'synthetic-app-integration',
        ),
        expected,
      );
      for (final (tenant, user) in [
        (
          '00000000-0000-0000-0000-000000000001',
          '00000000-0000-0000-0000-000000000002',
        ),
        ('synthetic-tenant-probe', 'another-user'),
        ('another-tenant', 'synthetic-app-integration'),
        ('SYNTHETIC-TENANT-PROBE', 'synthetic-app-integration'),
        ('synthetic-tenant-probe', ''),
      ]) {
        expect(
          JStudiosAppVersion.permitsSyntheticWebWriter(tenant, user),
          isFalse,
        );
      }
    },
  );
}
