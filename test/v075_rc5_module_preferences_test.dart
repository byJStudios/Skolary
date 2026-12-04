import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('RC5: disabled modules persist, pins remain independent and profiles isolated', () async {
    final first = AppSettingsController(storageScope: 'rc5-module-A');
    await first.load();
    expect(first.isNavigationEnabled('grades'), isTrue);
    expect(first.isNavigationEnabled('assessments'), isTrue);
    final pinsBefore = first.pinnedNavigation.toList();
    await first.setNavigationEnabled('grades', false);
    expect(first.isNavigationEnabled('grades'), isFalse);
    expect(first.pinnedNavigation, pinsBefore);

    final reopened = AppSettingsController(storageScope: 'rc5-module-A');
    await reopened.load();
    expect(reopened.isNavigationEnabled('grades'), isFalse);
    expect(reopened.pinnedNavigation, pinsBefore);
    final other = AppSettingsController(storageScope: 'rc5-module-B');
    await other.load();
    expect(other.isNavigationEnabled('grades'), isTrue);

    await reopened.setNavigationEnabled('grades', true);
    expect(reopened.isNavigationEnabled('grades'), isTrue);
    await reopened.setNavigationEnabled('overview', false);
    await reopened.setNavigationEnabled('settings', false);
    expect(reopened.isNavigationEnabled('overview'), isTrue);
    expect(reopened.isNavigationEnabled('settings'), isTrue);

    first.dispose();
    reopened.dispose();
    other.dispose();
  });
}
