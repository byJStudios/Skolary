import 'package:schul_manager_2/core/app_settings.dart';
import 'package:schul_manager_2/shared/design/workspace_header.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:schul_manager_2/core/access_control.dart';
import 'package:schul_manager_2/core/admin_panel.dart';
import 'package:schul_manager_2/core/microsoft_auth.dart';
import 'package:schul_manager_2/core/pilot_directory_lookup.dart';
import 'package:schul_manager_2/core/product_analytics.dart';
import 'package:schul_manager_2/core/product_analytics_choice.dart';

const admin = MicrosoftUser(
  id: '11111111-1111-4111-8111-111111111111',
  tenantId: MicrosoftAuthService.tenantId,
  email: 'owner@school.invalid',
  displayName: 'Owner',
);
const target = 'student@school.invalid';
const objectId = '22222222-2222-4222-8222-222222222222';

class FixtureAccess extends AccessControl {
  int revision = 3, approvals = 0;
  bool bound = false;
  bool analyticsFailure = false;
  int analyticsReads = 0;
  bool namedAnalytics = false;
  int deviceReads = 0;
  int consentWrites = 0;
  int deletions = 0;
  @override
  Future<void> eraseAnalyticsConfirmed(
    MicrosoftUser admin,
    IssuedAccess record,
    String revision,
  ) async {
    expect(record.email, target);
    expect(record.objectId, objectId);
    expect(revision, '11111111111111111111111111111111');
    deletions++;
  }

  @override
  Future<Map<String, ({String oid, ProductAnalyticsChoice choice})>>
  ownerAnalyticsRoster(MicrosoftUser admin) async => bound
      ? {
          target: (
            oid: objectId,
            choice: const ProductAnalyticsChoice(
              available: true,
              enabled: false,
              revision: '11111111111111111111111111111111',
            ),
          ),
        }
      : {};
  @override
  Future<ProductAnalyticsChoice> ownerAnalyticsChoice(
    MicrosoftUser admin,
    IssuedAccess record,
  ) async => const ProductAnalyticsChoice(
    available: true,
    enabled: false,
    revision: '11111111111111111111111111111111',
  );
  @override
  Future<({bool recorded, bool enabled})> confirmPriorAnalyticsConsent(
    MicrosoftUser admin,
    IssuedAccess record,
    String? expectedRevision, {
    bool basicOnly = false,
  }) async {
    expect(record.email, target);
    expect(expectedRevision, '11111111111111111111111111111111');
    expect(basicOnly, isTrue);
    consentWrites++;
    return (recorded: true, enabled: true);
  }

  @override
  Future<List<ProductAnalyticsAccount>> ownerAnalyticsAccounts(
    MicrosoftUser admin, {
    int days = 7,
  }) async => namedAnalytics
      ? [
          ProductAnalyticsAccount.fromJson({
            'email': target,
            'oid': objectId,
            'installations': 2,
            'opens': 7,
            'lastDay': 20833,
          }),
        ]
      : [];

  @override
  Future<List<ProductAnalyticsDevice>> ownerAnalyticsDevices(
    MicrosoftUser admin,
    ProductAnalyticsAccount account, {
    int days = 7,
  }) async {
    deviceReads++;
    expect(account.email, target);
    expect(account.oid, objectId);
    return [
      for (final (platform, device, channel) in [
        ('android', 'Samsung SM-S938B', 'public'),
        ('web', 'Chrome / Windows', 'pwa'),
      ])
        ProductAnalyticsDevice.fromJson({
          'platform': platform,
          'device': device,
          'channel': channel,
          'build': 87,
          'lastDay': 20833,
          'counts': {
            for (final metric in ProductMetric.values)
              metric.name: metric == ProductMetric.opens
                  ? (platform == 'web' ? 4 : 3)
                  : 0,
          },
        }),
    ];
  }

  @override
  Future<ProductAnalyticsSummary> ownerAnalytics(
    MicrosoftUser admin, {
    int days = 7,
  }) async {
    analyticsReads++;
    if (analyticsFailure) throw StateError('synthetic failure');
    return ProductAnalyticsSummary.fromJson({
      'v': 2,
      'days': days,
      'activeAccounts': namedAnalytics ? 1 : 0,
      'daily': [
        for (var i = 0; i < days; i++)
          {
            'day': 20833 - days + 1 + i,
            'users': i == days - 1 && namedAnalytics ? 1 : 0,
            'opens': i == days - 1 ? 7 : 0,
          },
      ],
      'installations': 2,
      'counts': {
        for (final metric in ProductMetric.values)
          metric.name: metric == ProductMetric.opens ? 7 : 0,
      },
      'byPlatform': [
        {'platform': 'android', 'installations': 1},
        {'platform': 'web', 'installations': 1},
      ],
      'byBuild': [
        {'build': 85, 'installations': 2},
      ],
      'otherBuilds': 0,
    });
  }

  IssuedAccess get entry => IssuedAccess(
    email: target,
    issuedAt: DateTime.utc(2026, 1, 1),
    expiresAt: DateTime.utc(2027, 1, 1),
    license: 'fixture-only',
    approved: true,
    objectId: bound ? objectId : null,
  );
  @override
  Future<String?> localPublicKey(MicrosoftUser admin) async =>
      AccessControl.trustedPublicKey;
  @override
  Future<({List<IssuedAccess> records, int consumed, int? revision})>
  issuedRegistryState(MicrosoftUser admin) async =>
      (records: [entry], consumed: 1, revision: revision);
  @override
  Future<List<IssuedAccess>> legacyIssuedLicenses(MicrosoftUser admin) async =>
      [];
  @override
  Future<IssuedAccess> approveResolvedAccount(
    MicrosoftUser admin,
    PilotDirectoryAccount account,
    int revision,
  ) async {
    expect(account.userPrincipalName, target);
    expect(account.objectId, objectId);
    expect(account.tenantId, admin.tenantId);
    expect(revision, this.revision);
    approvals++;
    bound = true;
    this.revision++;
    return entry;
  }
}

Future<void> openAnalytics(
  WidgetTester tester, [
  String label = 'Analytics',
  int index = 0,
]) async {
  final chip = find.widgetWithText(ChoiceChip, label);
  if (chip.evaluate().isNotEmpty) {
    await tester.tap(chip);
    return;
  }
  await tester.tap(find.byType(DropdownButton<int>).at(index));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Optional local screenshot evidence uses the pinned SDK's normal fonts.
  // Never bundle or copy font files into the evidence directory.
  const fontRoot = String.fromEnvironment('SKOLARY_SYNTHETIC_OWNER_FONTS');
  if (fontRoot.isNotEmpty) {
    setUpAll(() async {
      final text = FontLoader('Roboto');
      for (final name in [
        'roboto-regular.ttf',
        'roboto-medium.ttf',
        'roboto-bold.ttf',
      ]) {
        text.addFont(
          Future.value(
            ByteData.sublistView(File('$fontRoot/$name').readAsBytesSync()),
          ),
        );
      }
      await text.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('$fontRoot/materialicons-regular.otf').readAsBytesSync(),
            ),
          ),
        );
      await icons.load();
    });
  }
  final enabled =
      AccessControl.directoryAdmissionEnabled &&
      AccessControl.adminObjectId == admin.id &&
      AccessControl.trustedPublicKey.isNotEmpty;
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  Future<void> open(
    WidgetTester tester,
    FixtureAccess access,
    Future<PilotDirectoryAccount> Function(String) lookup,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      JStudiosAdminPanel(
        admin: admin,
        access: access,
        directoryLookup: lookup,
        onClose: () {},
      ),
    );
    await tester.pumpAndSettle();
  }

  if (enabled && ProductAnalyticsPolicy.ownerPanelEnabled) {
    testWidgets(
      'owner glass covers system inset when scrolling and back closes panel',
      (tester) async {
        tester.view.physicalSize = const Size(412, 840);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 36);
        addTearDown(tester.view.reset);
        final settings = AppSettingsController(storageScope: 'owner-ui')
          ..glassEnabled = true
          ..glassBlur = 12;
        addTearDown(settings.dispose);
        var back = 0;
        await tester.pumpWidget(
          JStudiosAdminPanel(
            admin: admin,
            access: FixtureAccess(),
            settings: settings,
            onClose: () => back++,
          ),
        );
        await tester.pumpAndSettle();
        await openAnalytics(tester);
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.byType(HeaderGlass));
        expect(rect.top, 0);
        expect(rect.height, kToolbarHeight + 36);
        expect(
          tester.getTopLeft(find.text('JStudios Owner Panel')).dy,
          greaterThanOrEqualTo(36),
        );
        await tester.drag(find.byType(ListView).first, const Offset(0, -320));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byKey(const ValueKey('workspace-header-blur'))),
          rect,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(back, 1);
      },
    );
  }
  testWidgets(
    'pending approval can be bound on phone without an invitation code',
    (tester) async {
      final access = FixtureAccess();
      var calls = 0;
      await open(tester, access, (email) async {
        calls++;
        expect(email, target);
        return const PilotDirectoryAccount(
          tenantId: MicrosoftAuthService.tenantId,
          objectId: objectId,
          userPrincipalName: target,
        );
      });
      final button = find.byTooltip('Konto zuordnen');
      await tester.scrollUntilVisible(
        button,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Kontozuordnung ausstehend'), findsOneWidget);
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button.hitTestable());
      await tester.pumpAndSettle();
      expect(calls, ProductAnalyticsPolicy.ownerPanelEnabled ? 2 : 1);
      expect(access.approvals, 1);
      expect(find.textContaining('Dauerhaft freigegeben'), findsOneWidget);
      expect(find.byTooltip('Einladung anzeigen'), findsNothing);
      expect(find.text('Gültigkeitsdauer'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !enabled,
  );

  testWidgets(
    'directory not found preserves confirmed list and never writes approval',
    (tester) async {
      final access = FixtureAccess();
      await open(tester, access, (_) async {
        throw const PilotDirectoryException(PilotDirectoryFailure.notFound);
      });
      final button = find.byTooltip('Konto zuordnen');
      await tester.scrollUntilVisible(
        button,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button.hitTestable());
      await tester.pumpAndSettle();
      expect(access.approvals, 0);
      expect(access.bound, isFalse);
      // The error card can move the unchanged roster outside the lazy
      // ListView's viewport; scroll back to the row before inspecting it.
      await tester.scrollUntilVisible(
        button,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Kontozuordnung ausstehend'), findsOneWidget);
      expect(find.byTooltip('Konto zuordnen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !enabled,
  );
  testWidgets(
    'Owner Panel navigation, signed-adapter boundary, failure and roster return',
    (tester) async {
      final access = FixtureAccess();
      await open(tester, access, (_) async => throw StateError('not needed'));
      expect(find.text('JStudios Owner Panel'), findsOneWidget);
      await openAnalytics(tester);
      await tester.pumpAndSettle();
      expect(access.analyticsReads, 1);
      expect(find.text('Aktive Installationen'), findsOneWidget);
      expect(tester.takeException(), isNull);
      access.analyticsFailure = true;
      await tester.tap(find.byTooltip('Analytics aktualisieren'));
      await tester.pumpAndSettle();
      expect(access.analyticsReads, 2);
      expect(
        find.text('Analytics konnte lokal nicht verarbeitet werden.'),
        findsOneWidget,
      );
      expect(find.text('Aktive Installationen'), findsNothing);
      await openAnalytics(tester, 'Benutzerverwaltung', 0);
      await tester.pumpAndSettle();
      expect(find.text('Administrator: ${admin.email}'), findsOneWidget);
    },
    skip: !enabled || !ProductAnalyticsPolicy.ownerPanelEnabled,
  );

  testWidgets('ordinary account cannot open owner panel', (tester) async {
    final access = FixtureAccess();
    await tester.pumpWidget(
      MaterialApp(
        home: JStudiosAdminPanel(
          admin: const MicrosoftUser(
            id: objectId,
            tenantId: MicrosoftAuthService.tenantId,
            email: target,
            displayName: 'Fixture',
          ),
          access: access,
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Zugriff verweigert.'), findsOneWidget);
    expect(access.analyticsReads, 0);
  }, skip: !enabled || !ProductAnalyticsPolicy.ownerPanelEnabled);
  for (final size in [
    const Size(360, 780),
    const Size(800, 1100),
    const Size(1440, 900),
  ]) {
    testWidgets('integrated Owner Panel responsive at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: JStudiosAdminPanel(
            admin: admin,
            access: FixtureAccess(),
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openAnalytics(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Analytics aktualisieren'));
      await tester.pumpAndSettle();
      expect(find.text('Aktive Installationen'), findsOneWidget);
      expect(tester.takeException(), isNull);
      const output = String.fromEnvironment(
        'SKOLARY_SYNTHETIC_OWNER_SCREENSHOTS',
      );
      if (output.isNotEmpty) {
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File('$output/OwnerPanel_${size.width.toInt()}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }, skip: !enabled || !ProductAnalyticsPolicy.ownerPanelEnabled);
  }
  testWidgets(
    'named analytics expands verified account and distinct reported devices',
    (tester) async {
      final access = FixtureAccess()..namedAnalytics = true;
      await open(
        tester,
        access,
        (address) async => PilotDirectoryAccount(
          tenantId: admin.tenantId,
          objectId: objectId,
          userPrincipalName: target,
          displayName: 'Synthetic Student',
        ),
      );
      await openAnalytics(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Analytics aktualisieren'));
      await tester.pumpAndSettle();
      await openAnalytics(tester, '90 Tage', 1);
      await tester.pumpAndSettle();
      expect(find.textContaining('Letzte 90 UTC-Kalendertage'), findsOneWidget);
      await openAnalytics(tester, 'Diagnose', 0);
      await tester.pumpAndSettle();
      final account = find.text(target);
      await tester.scrollUntilVisible(
        account,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(access.deviceReads, 0);
      await tester.ensureVisible(account);
      await tester.pumpAndSettle();
      await tester.tap(account);
      await tester.pumpAndSettle();
      expect(access.deviceReads, 1);
      expect(find.text('Synthetic Student'), findsOneWidget);
      final phone = find.textContaining('Samsung SM-S938B');
      await tester.scrollUntilVisible(
        phone,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(phone, findsOneWidget);
      expect(find.textContaining('Galaxy S25 Ultra'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final browser = find.textContaining('Chrome / Windows');
      await tester.scrollUntilVisible(
        browser,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(browser, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !enabled || !ProductAnalyticsPolicy.ownerPanelEnabled,
  );
  testWidgets(
    'owner reactivation and analytics deletion require separate confirmations',
    (tester) async {
      final access = FixtureAccess()..bound = true;
      await open(
        tester,
        access,
        (address) async => PilotDirectoryAccount(
          tenantId: admin.tenantId,
          objectId: objectId,
          userPrincipalName: target,
        ),
      );
      final action = find.byTooltip('Analytics-Status und Freigabe');
      await tester.scrollUntilVisible(
        action,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Analytics reaktivieren'), findsOneWidget);
      expect(access.consentWrites, 0);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(access.consentWrites, 0);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reaktivieren'));
      await tester.pumpAndSettle();
      expect(access.consentWrites, 1);
      final deleteAction = find.byTooltip('Nutzungsstatistik löschen');
      await tester.scrollUntilVisible(
        deleteAction,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(deleteAction);
      await tester.pumpAndSettle();
      await tester.tap(deleteAction);
      await tester.pumpAndSettle();
      expect(find.textContaining(objectId), findsOneWidget);
      expect(find.textContaining('Archivschlüssel'), findsOneWidget);
      expect(find.textContaining(target), findsWidgets);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(access.deletions, 0);
      await tester.tap(deleteAction);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('analytics-erase-confirm')));
      await tester.pumpAndSettle();
      expect(access.deletions, 1);
      expect(tester.takeException(), isNull);

      expect(tester.takeException(), isNull);
    },
    skip: !enabled || !ProductAnalyticsPolicy.ownerPanelEnabled,
  );
}
