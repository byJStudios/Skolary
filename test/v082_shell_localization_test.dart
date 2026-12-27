import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/app/app_shell.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/core/app_strings.dart';
import 'package:schul_manager_2/core/excuse_strings.dart';
import 'package:schul_manager_2/core/shell_strings.dart';

import 'package:schul_manager_2/features/timetable/calendar_page.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  const languages = ['de', 'en', 'lb', 'ru', 'pl', 'tr', 'uk'];
  test('all shell messages have complete Unicode strings', () {
    for (final language in languages) {
      final strings = ShellStrings(language);
      for (final key in ShellMessage.values) {
        expect(strings(key).trim(), isNotEmpty);
        expect(strings(key), isNot(contains('\uFFFD')));
      }
    }
  });
  for (final language in languages) {
    testWidgets(
      'settings section labels and signed-out sync render in $language',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final settings = AppSettingsController()..language = language;
        addTearDown(settings.dispose);
        final u = ShellStrings(language);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsPanel(
                settings: settings,
                texts: AppStrings(language),
                revisionMode: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(ExcuseStrings(language)(ExcuseMessage.settingsTitle)),
          findsWidgets,
        );
        await tester.tap(find.byKey(const ValueKey('settings-sync')));
        await tester.pumpAndSettle();
        final offline = find.widgetWithIcon(ListTile, Icons.cloud_off_outlined);
        expect(
          find.descendant(
            of: offline,
            matching: find.text(u(ShellMessage.signInFirst)),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets('collapsed navigation uses localized tooltip in $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rail = ValueNotifier<bool>(true);
      addTearDown(rail.dispose);
      final label = ShellStrings(language)(ShellMessage.openNavigation);
      final day = ValueNotifier(DateTime(2026, 11, 23));
      addTearDown(day.dispose);
      final previous = JStudiosV070Strings.text(language, 'previousWeek');
      final next = JStudiosV070Strings.text(language, 'nextWeek');
      final pick = JStudiosV070Strings.text(language, 'chooseDate');
      var picked = false;
      await tester.pumpWidget(
        MaterialApp(
          home: JStudiosV040Navigation(
            titles: const [
              'Home',
              'Grades',
              'Calendar',
              'Report',
              'Subjects',
              'Settings',
            ],
            icons: List.filled(6, Icons.widgets_outlined),
            selectedIndex: 2,
            onSelect: (_) {},
            content: const SizedBox(),
            onProfileTap: () {},
            profileLabel: 'Profile',
            profileName: 'Fixture',
            moreLabel: 'More',
            openNavigationLabel: label,
            calendarDaySelection: day,
            onCalendarPickDate: () => picked = true,
            previousWeekLabel: previous,
            nextWeekLabel: next,
            pickDateLabel: pick,
            railCollapseController: rail,
            reduceMotion: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip(label), findsOneWidget);
      await tester.tap(find.byTooltip(label));
      await tester.pumpAndSettle();
      expect(rail.value, isFalse);
      expect(find.byTooltip(previous), findsOneWidget);
      expect(find.byTooltip(next), findsOneWidget);
      expect(find.byTooltip(pick), findsOneWidget);
      await tester.tap(find.byTooltip(next));
      await tester.pumpAndSettle();
      expect(day.value, DateTime(2026, 11, 30));
      await tester.tap(find.byTooltip(previous));
      await tester.pumpAndSettle();
      expect(day.value, DateTime(2026, 11, 23));
      await tester.tap(find.byTooltip(pick));
      expect(picked, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
