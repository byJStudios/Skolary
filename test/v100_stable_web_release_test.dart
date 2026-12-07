import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/app_version.dart';
import 'package:schul_manager_2/core/sync_strings.dart';

void main() {
  test(
    'stable web requires regular directory, legal and web feature gates',
    () {
      const expected =
          bool.fromEnvironment('SKOLARY_STABLE_WEB_RELEASE') &&
          bool.fromEnvironment('SKOLARY_STABLE_BRANDING') &&
          bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') &&
          bool.fromEnvironment('SKOLARY_PILOT_WEB') &&
          bool.fromEnvironment('SKOLARY_LEGAL_GATE_REQUIRED') &&
          bool.fromEnvironment('SKOLARY_ADMISSION_DIRECTORY_ENABLED') &&
          !bool.fromEnvironment('SKOLARY_WEB_WRITER_COMPILE_PREVIEW') &&
          !bool.fromEnvironment('SKOLARY_NATIVE_PILOT_INSPECTION') &&
          !JStudiosAppVersion.revisionAccountPreview;
      expect(JStudiosAppVersion.stableWebRelease, expected);
      final writer = expected && JStudiosAppVersion.privateWebSilentReceive;
      const tenant = '00000000-0000-0000-0000-000000000001';
      const user = '00000000-0000-0000-0000-000000000002';
      expect(JStudiosAppVersion.permitsStableWebWriter(tenant, user), writer);
      for (final (t, u) in [
        ('synthetic-tenant-probe', 'synthetic-app-integration'),
        (tenant, ''),
        ('00000000-0000-0000-0000-000000000000', user),
        (tenant, '00000000-0000-0000-0000-000000000000'),
        ('invalid', user),
      ]) {
        expect(JStudiosAppVersion.permitsStableWebWriter(t, u), isFalse);
      }
      expect(
        JStudiosAppVersion.parallelSignaturePortalPreview,
        JStudiosAppVersion.pilotWeb &&
            JStudiosAppVersion.signatureV3Enabled &&
            (expected ||
                const bool.fromEnvironment(
                  'SKOLARY_PARALLEL_SIGNATURE_PORTAL_PREVIEW',
                )),
      );
    },
  );
  test('all seven languages include stable sync copy', () {
    for (final lang in ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk']) {
      final strings = SyncStrings(lang);
      for (final message in [
        SyncMessage.webSyncTitle,
        SyncMessage.webSyncHint,
        SyncMessage.webSyncDisabled,
        SyncMessage.webSyncUnconfirmed,
        SyncMessage.webSyncPermissionHint,
      ]) {
        expect(strings(message).trim(), isNotEmpty);
      }
    }
  });
}
