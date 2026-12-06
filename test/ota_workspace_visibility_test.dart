import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/core/updates/ota_workspace_visibility.dart';

void main() {
  test(
    'Android visible inactive is allowed, but hidden and paused are not',
    () {
      for (final state in AppLifecycleState.values) {
        expect(
          otaWorkspaceVisible(state, platform: TargetPlatform.android),
          state == AppLifecycleState.resumed ||
              state == AppLifecycleState.inactive,
        );
      }
      expect(
        otaWorkspaceVisible(null, platform: TargetPlatform.android),
        isTrue,
      );
    },
  );

  test('other native platforms retain the resumed-only requirement', () {
    for (final platform in TargetPlatform.values.where(
      (p) => p != TargetPlatform.android,
    )) {
      for (final state in AppLifecycleState.values) {
        expect(
          otaWorkspaceVisible(state, platform: platform),
          state == AppLifecycleState.resumed,
        );
      }
    }
  });
}
