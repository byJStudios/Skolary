import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/login_strings.dart';
import 'package:schul_manager_2/main.dart' show JStudiosAccessGate;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:schul_manager_2/app/navigation/adaptive_navigation.dart';

import 'package:schul_manager_2/app/navigation/windows_caption.dart';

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

  testWidgets(
    'Windows restores to login without resize and repaints on resume',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        FlutterSecureStorage.setMockInitialValues({});
        await LoginLanguagePreference().confirmInitial('de');
        final size = tester.view.physicalSize;
        await tester.pumpWidget(const JStudiosAccessGate());
        await tester.pumpAndSettle();
        expect(
          find.text(const LoginStrings('de')(LoginMessage.restore)),
          findsNothing,
        );
        expect(
          find.text(const LoginStrings('de')(LoginMessage.welcome)),
          findsOneWidget,
        );
        final count = calls.where((c) => c.method == 'sessionFrame').length;
        expect(count, greaterThanOrEqualTo(2));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(
          calls.where((c) => c.method == 'sessionFrame').length,
          greaterThan(count),
        );
        expect(tester.view.physicalSize, size);
        expect(calls.any((c) => c.method == 'maximize'), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('restored workspace keeps native client bounds during handoff', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await WindowsCaptionFrame.prepare();
      for (final phase in ['login', 'workspace']) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(phase),
            builder: windowsCaptionBuilder,
            home: Text(phase),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(calls.first.method, 'prepareCaption');
      expect(calls.where((c) => c.method == 'configure'), hasLength(2));
      expect(calls.where((c) => c.method == 'disable'), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(calls.last.method, 'disable');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  Widget host({
    required TargetPlatform platform,
    double scale = 1,
    VoidCallback? sync,
  }) => MaterialApp(
    builder: (context, child) => windowsCaptionBuilder(
      context,
      LayoutBuilder(
        builder: (_, bounds) => FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: bounds.maxWidth / scale,
            height: bounds.maxHeight / scale,
            child: child,
          ),
        ),
      ),
      uiScale: scale,
    ),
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
      syncBadge: IconButton(
        key: const ValueKey('test-sync'),
        onPressed: sync,
        icon: const Icon(Icons.cloud_done_outlined),
      ),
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
      expect(max.top, 0);
      expect(rect.right, 1280);
      expect(tester.getSize(find.byType(AppBar)).height, 64);
      expect(tester.getTopLeft(find.byType(AppBar)).dy, 0);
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
      expect(tester.getRect(controls).right, 440);
      expect(tester.getSize(find.byType(AppBar)).height, 68);
      expect(tester.getTopLeft(find.byType(AppBar)).dy, 0);
      final dialog = showDialog<void>(
        context: tester.element(find.text('Workspace')),
        builder: (_) => const AlertDialog(title: Text('Modal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Modal'), findsOneWidget);
      expect(controls, findsOneWidget);
      expect(calls.any((c) => c.method == 'disable'), isFalse);
      Navigator.of(tester.element(find.text('Modal'))).pop();
      await tester.pumpAndSettle();
      await dialog;
      expect(tester.getTopLeft(find.byType(AppBar)).dy, 0);
      final navigator = Navigator.of(tester.element(find.text('Workspace')));
      final screen = navigator.push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => const Scaffold(key: ValueKey('setup-screen')),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('setup-screen'))).dy,
        36,
      );
      expect(tester.getRect(controls).topRight, const Offset(440, 0));
      navigator.pop();
      await tester.pumpAndSettle();
      await screen;
      expect(tester.getTopLeft(find.byType(AppBar)).dy, 0);
      expect(calls.any((c) => c.method == 'disable'), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(calls.any((c) => c.method == 'disable'), isTrue);
    },
  );

  testWidgets(
    'Integrated workspace keeps sync clickable and uses native caption width at every UI scale',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.binding.setSurfaceSize(const Size(960, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var count = 0;
      for (final scale in [.5, .75, 1.0, 1.25, 1.5, 2.0, 3.0]) {
        await tester.pumpWidget(
          host(
            platform: TargetPlatform.windows,
            scale: scale,
            sync: () => count++,
          ),
        );
        await tester.pumpAndSettle();
        final bar = tester.getRect(find.byType(AppBar));
        final controls = tester.getRect(
          find.byKey(const ValueKey('windows-caption-controls')),
        );
        final sync = find.byKey(const ValueKey('test-sync'));
        expect(bar.top, closeTo(0, .01));
        expect(bar.bottom, greaterThanOrEqualTo(controls.bottom - .01));
        expect(controls.right, 960);
        expect(controls.width, 130);
        expect(
          tester.getRect(sync).right,
          lessThanOrEqualTo(controls.left + .01),
        );
        final previous = count;
        await tester.tap(sync);
        await tester.pumpAndSettle();
        expect(count, previous + 1);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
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
