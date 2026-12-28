import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/app_version.dart';

void main() {
  test('Stable identity keeps the package counter internal', () {
    expect(JStudiosAppVersion.packageVersion, '1.1.1+104');
    if (!JStudiosAppVersion.nativePilotInspection &&
        (!JStudiosAppVersion.privateWebPreview ||
            JStudiosAppVersion.stableWebRelease)) {
      expect(JStudiosAppVersion.badge, 'v1.1.1 Stable');
      expect(JStudiosAppVersion.release, 'v1.1.1 Stable');
    }
  });
}
