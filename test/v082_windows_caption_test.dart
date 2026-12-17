import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

void main() {
  const channel = MethodChannel('jstudios/skolary/windows_caption');
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'configure' ? false : null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Widget host({required TargetPlatform platform}) => MaterialApp(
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
      content: const Center(child: Text('Workspace')),
      onProfileTap: () {},
      profileLabel: 'Profile',
      profileName: 'Fixture',
      moreLabel: 'More',
      showDeveloperBadge: true,
      syncBadge: const Icon(Icons.cloud_done_outlined),
      reduceMotion: true,
    ),
  );

  testWidgets(
    'Windows caption reserves controls and reports real scaled bounds',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = const Size(1920, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(host(platform: TargetPlatform.windows));
      await tester.pumpAndSettle();
      final controls = find.byKey(const ValueKey('windows-caption-controls'));
      expect(controls, findsOneWidget);
      final rect = tester.getRect(controls);
      final max = tester.getRect(find.byTooltip('Maximize'));
      final values =
          calls.lastWhere((c) => c.method == 'configure').arguments as List;
      expect(values.sublist(4, 8), [
        (max.left * 1.5).round(),
        (max.top * 1.5).round(),
        (max.right * 1.5).round(),
        (max.bottom * 1.5).round(),
      ]);
      expect(values[2], lessThanOrEqualTo((rect.left * 1.5).round()));
      expect(values.length, 10);
      expect(max.size, const Size(42, 36));
      expect(max.top, greaterThanOrEqualTo(12));
      expect(tester.getSize(find.byType(AppBar)).height, 64);
      expect(tester.getTopLeft(find.byType(AppBar)).dy, 12);
      expect(values[8], inInclusiveRange(0, 0xFFFFFF));
      expect(values[9], 0);
      await tester.tap(find.byTooltip('Minimize'));
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.method == 'minimize'), isTrue);
      await tester.tap(find.byTooltip('Maximize'));
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.method == 'maximize'), isTrue);
      tester.view.physicalSize = const Size(660, 900);
      await tester.pumpAndSettle();
      expect(controls, findsOneWidget);
      expect(tester.getRect(controls).right, lessThanOrEqualTo(440));
      expect(tester.getSize(find.byType(AppBar)).height, 68);
      expect(tester.getTopLeft(find.byType(AppBar)).dy, 12);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(calls.any((c) => c.method == 'disable'), isTrue);
    },
  );

  testWidgets('Android does not call native caption bridge', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(host(platform: TargetPlatform.android));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('windows-caption-controls')),
      findsNothing,
    );
    expect(calls, isEmpty);
  });
}
