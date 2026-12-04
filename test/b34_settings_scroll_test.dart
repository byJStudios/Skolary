import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';
import 'package:schul_manager_2/features/settings/settings_layout.dart';

class _VariableSection extends StatefulWidget {
  const _VariableSection({required this.onMount});
  final VoidCallback onMount;
  @override
  State<_VariableSection> createState() => _VariableSectionState();
}

class _VariableSectionState extends State<_VariableSection> {
  bool loaded = false;
  @override
  void initState() {
    super.initState();
    widget.onMount();
    Future<void>.delayed(const Duration(milliseconds: 80), () {
      if (mounted) setState(() => loaded = true);
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: loaded ? 820 : 75,
    child: const Text('Signature section'),
  );
}

void main() {
  const settingsKey = ValueKey('v0491-settings-compact-scroll');
  const pillKey = ValueKey('jstudios-bottom-pill');
  const footerKey = ValueKey('b34-last-settings-item');
  Future<void> mount(
    WidgetTester tester,
    VoidCallback onMount, {
    double width = 390,
    double bottom = 0,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 844);
    tester.view.padding = FakeViewPadding(bottom: bottom);
    tester.view.viewPadding = FakeViewPadding(bottom: bottom);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosV040Navigation(
          titles: const [
            'Home',
            'Grades',
            'Plan',
            'Report',
            'Subjects',
            'Settings',
          ],
          icons: const [
            Icons.home,
            Icons.grade,
            Icons.calendar_month,
            Icons.school,
            Icons.book,
            Icons.settings,
          ],
          selectedIndex: 5,
          onSelect: (_) {},
          onProfileTap: () {},
          profileLabel: 'Profile',
          profileName: 'Test',
          moreLabel: 'More',
          oled: true,
          reduceMotion: true,
          content: Column(
            children: [
              const SizedBox(height: 94, child: Text('Settings')),
              Expanded(
                child: JStudiosV042SettingsLayout(
                  labels: const [
                    'Profile',
                    'Appearance',
                    'Overview',
                    'School',
                    'Signatures',
                    'Sync',
                    'Privacy',
                    'About',
                  ],
                  icons: List.filled(8, Icons.settings),
                  oled: true,
                  sections: [
                    const SizedBox(height: 400, child: Text('Profile')),
                    const SizedBox(height: 1200, child: Text('Appearance')),
                    const SizedBox(height: 140, child: Text('Overview')),
                    const SizedBox(height: 230, child: Text('School')),
                    _VariableSection(onMount: onMount),
                    const SizedBox(height: 420, child: Text('Sync')),
                    const SizedBox(height: 310, child: Text('Privacy')),
                    const SizedBox(
                      height: 400,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Text(
                          'Flutter · Dart · Material 3',
                          key: footerKey,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
  }

  Finder scrollable() => find.descendant(
    of: find.byKey(settingsKey),
    matching: find.byType(Scrollable),
  );
  ScrollPosition position(WidgetTester tester) =>
      tester.state<ScrollableState>(scrollable()).position;
  Future<void> toEnd(WidgetTester tester) async {
    // Force the end even on a lazily estimated scroll extent.
    for (var i = 0; i < 14; i++) {
      final p = position(tester);
      p.jumpTo(p.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      if (find.byKey(footerKey).evaluate().isNotEmpty && p.extentAfter < 1) {
        break;
      }
    }
  }

  for (final width in [360.0, 390.0]) {
    testWidgets('compact $width: footer scrolls above real floating pill', (
      tester,
    ) async {
      await mount(tester, () {}, width: width, bottom: width == 360 ? 24 : 0);
      await toEnd(tester);
      final footer = tester.getRect(find.byKey(footerKey));
      final pill = tester.getRect(find.byKey(pillKey));
      expect(footer.bottom, lessThanOrEqualTo(pill.top - 8));
      expect(position(tester).extentAfter, lessThan(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'compact sections remain mounted and reverse drag keeps stable geometry',
    (tester) async {
      var mounts = 0;
      await mount(tester, () => mounts++);
      expect(
        mounts,
        1,
        reason: 'the finite settings sections must be mounted before scrolling',
      );
      final p = position(tester);
      final extent = p.maxScrollExtent;
      await toEnd(tester);
      expect(p.maxScrollExtent, closeTo(extent, 0.1));
      final before = p.pixels;
      final start = tester.getCenter(find.byKey(settingsKey));
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 5; i++) {
        final old = p.pixels;
        await gesture.moveBy(const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 50));
        expect(old - p.pixels, inInclusiveRange(-1.0, 31.0));
        expect(p.maxScrollExtent, closeTo(extent, 0.1));
      }
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(before - p.pixels, inInclusiveRange(80.0, 151.0));
      p.jumpTo(0);
      await tester.pumpAndSettle();
      await toEnd(tester);
      expect(mounts, 1);
      expect(p.maxScrollExtent, closeTo(extent, 0.1));
      expect(tester.takeException(), isNull);
    },
  );
}
