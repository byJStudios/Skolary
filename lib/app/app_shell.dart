import '../domain/sync/profile_document.dart' show ProfileField;
import 'navigation/windows_caption.dart';
import '../core/sync_strings.dart';
import '../shared/widgets/floating_modal_sheet.dart';
import '../shared/widgets/skolary_wordmark.dart';
import '../core/app_brand.dart';
import '../core/app_version.dart';
import '../core/access_control.dart';
import '../core/product_analytics.dart';
import '../core/product_analytics_choice.dart';
import '../core/workspace_edit_gate.dart';
import '../features/profile/analytics_choice_dialog.dart';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../features/settings/skolary_acknowledgements.dart';

import '../core/app_settings.dart';
import '../core/backup_strings.dart';
import '../core/app_strings.dart';
import '../core/excuse_strings.dart';
import '../core/shell_strings.dart';
import '../core/oobe_strings.dart';
import '../features/onboarding/oobe_guide.dart';
import '../features/onboarding/first_run_replay.dart';
import '../core/legal_release_bundle.dart';
import '../core/legal_strings.dart';
import '../shared/l10n/profile_ui_strings.dart';
import '../shared/l10n/assessment_ui_strings.dart';
import '../shared/l10n/calendar_ui_strings.dart';
import '../shared/widgets/language_flag.dart';
import '../core/microsoft_auth.dart';
import '../core/user_profile.dart';
import 'navigation/adaptive_navigation.dart';
import 'navigation/navigation_gestures.dart';
import '../shared/layout/flex_mode.dart';
import '../shared/layout/flex_layout.dart';
import '../shared/layout/flex_module.dart';
import '../features/school/school_workspace.dart';
import '../features/dashboard/school_overview.dart';
import '../features/timetable/calendar_page.dart';
import '../features/settings/settings_browser.dart';
import '../core/design_strings.dart';
import '../features/settings/ota_update_panel.dart';
import '../features/settings/ota_workspace_host.dart';
import '../features/settings/web_workspace_update_host.dart';
import '../features/excuses/signature_v3_controller.dart';
import '../features/excuses/signature_sync_controller.dart';
import '../features/excuses/signature_v3_store.dart';

import '../core/updates/ota_install_preparation.dart';
import '../core/updates/profile_update_activity.dart';
import '../data/school_repository.dart';
import '../features/settings/glass_controls.dart';
import '../shared/design/adaptive_glass.dart';
import '../shared/design/glass_panel.dart';
import '../shared/design/glass_theme.dart';
import '../shared/design/prism_surface.dart';
import '../shared/design/color_pairs.dart';
import '../features/settings/color_settings.dart';
import '../features/excuses/excuses.dart';
import '../features/excuses/signatures.dart';
import '../features/excuses/signature_templates.dart';
import '../features/settings/school_share_panel.dart';
import '../features/assessments/assessments.dart';
import '../features/settings/navigation_settings.dart';
import '../features/settings/sync_panel.dart';
import '../features/settings/private_web_backup_panel.dart';
import '../features/settings/private_web_storage_panel.dart';
import '../features/settings/private_web_sync_inspection_panel.dart';
import '../features/settings/private_web_receive_panel.dart';
import '../data/sync/private_web_receive_coordinator.dart';
import '../data/sync/private_web_receive_service.dart'
    show PrivateWebReceiveStatus;
import '../data/sync/private_web_sync_inspector.dart';
import '../data/sync/sync_coordinator.dart';
import '../data/sync/sync_service.dart' show JStudiosV080SyncStatus;
import '../data/sync/revision_sync_session_controller.dart';
import '../features/settings/revision_sync_panel.dart';

// Skolary by JStudios
// Version 0.7.4 - School Essentials
//
// Pure OLED verwendet ausschliesslich schwarze Flaechen.
// Die visuelle Hierarchie entsteht durch Konturen,
// Trennlinien und die gewaehlte Akzentfarbe.

class OledDesign {
  static const Color background = JStudiosV072Palette.black;
  static const Color outerLine = JStudiosV072Palette.outline;
  static const Color innerLine = JStudiosV072Palette.subtleOutline;
  static const Color divider = JStudiosV072Palette.divider;
  static const Color mutedLine = JStudiosV072Palette.subtleOutline;
  static const Color glassLow = JStudiosV072Palette.low;
  static const Color glass = JStudiosV072Palette.glass;
  static const Color glassHigh = JStudiosV072Palette.high;
  static const Color highlight = JStudiosV072Palette.blue;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JStudiosLoginGate());
}

class JStudiosLoginGate extends StatefulWidget {
  const JStudiosLoginGate({super.key});

  @override
  State<JStudiosLoginGate> createState() => _JStudiosLoginGateState();
}

class _JStudiosLoginGateState extends State<JStudiosLoginGate> {
  final MicrosoftAuthService _auth = MicrosoftAuthService();
  final UserProfileRepository _repository = UserProfileRepository();

  MicrosoftUser? _user;
  LocalUserProfile? _profile;
  AppSettingsController? _settings;

  bool _loading = false;
  String? _error;

  Future<void> _signIn() async {
    if (_loading) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final user = await _auth.signIn();

      final settings = AppSettingsController(
        storageScope: 'entra-${user.tenantId}-${user.id}',
      );

      await settings.load();
      final profile = await _repository.load(user);

      if (!mounted) {
        settings.dispose();
        return;
      }

      setState(() {
        _user = user;
        _profile = profile;
        _settings = settings;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _saveProfile(LocalUserProfile profile) async {
    final user = _user;
    if (user == null) return;

    await _repository.save(user, profile);

    if (mounted && identical(_user, user)) {
      setState(() {
        _profile = profile;
      });
    }
  }

  void _signOut() {
    final oldSettings = _settings;

    setState(() {
      _user = null;
      _profile = null;
      _settings = null;
      _error = null;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldSettings?.dispose();
    });
  }

  @override
  void dispose() {
    _settings?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_user != null && _profile != null && _settings != null) {
      return SchulManagerApp(
        settings: _settings!,
        user: _user,
        profile: _profile,
        onSaveProfile: _saveProfile,
        onSignOut: _signOut,
      );
    }

    return MaterialApp(
      title: SkolaryBrand.appTitle,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF4778DF),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF4778DF),
        brightness: Brightness.dark,
      ),
      themeMode: ThemeMode.system,
      builder: windowsCaptionBuilder,
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.school_outlined, size: 64),
                      const SizedBox(height: 20),
                      const Text(
                        SkolaryBrand.fullName,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (JStudiosAppVersion.developerBadge) ...[
                        const SizedBox(height: 8),
                        const Text(
                          JStudiosAppVersion.release,
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 28),
                      const Text(
                        'Melde dich mit deinem schulischen '
                        'Microsoft-365-Konto an.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: _loading ? null : _signIn,
                        icon: _loading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.login),
                        label: Text(
                          _loading
                              ? 'Microsoft-Anmeldung läuft ...'
                              : 'Mit Microsoft 365 anmelden',
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 18),
                        SelectableText(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SchulManagerApp extends StatelessWidget {
  const SchulManagerApp({
    super.key,
    required this.settings,
    this.user,
    this.profile,
    this.profileStatus = ProfileUiMessage.photoLocal,
    this.onSaveProfile,
    this.onSignOut,
    this.profilePhoto,
    this.onOpenProfile,
    this.onEditFullProfile,
    this.privateWebSyncInspect,
    this.privateWebReceive,
    this.revisionSync,
    this.revisionOnly = false,
    this.overviewRepository,
    this.prepareRevision,
    this.onProductMetric,
    this.analyticsChoice,
  });

  final AppSettingsController settings;
  final MicrosoftUser? user;
  final LocalUserProfile? profile;
  final ProfileUiMessage profileStatus;
  final Future<void> Function(LocalUserProfile)? onSaveProfile;
  final VoidCallback? onSignOut;
  final Uint8List? profilePhoto;
  final void Function(BuildContext, bool)? onOpenProfile;
  final Future<void> Function(BuildContext, [ProfileField?])? onEditFullProfile;
  final Future<PrivateWebSyncInspection> Function()? privateWebSyncInspect;
  final PrivateWebReceiveRunner? privateWebReceive;
  final RevisionSyncSessionController? revisionSync;
  final bool revisionOnly;
  final JStudiosSchoolRepository? overviewRepository;
  final Future<void> Function()? prepareRevision;
  final ValueChanged<ProductMetric>? onProductMetric;
  final ProductAnalyticsChoiceController? analyticsChoice;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        final texts = AppStrings(settings.effectiveLanguage);
        final isOled = settings.themeMode == AppThemeMode.oled;

        final themeMode = switch (settings.themeMode) {
          AppThemeMode.system => ThemeMode.system,
          AppThemeMode.light => ThemeMode.light,
          AppThemeMode.dark => ThemeMode.dark,
          AppThemeMode.oled => ThemeMode.dark,
        };

        // Eigene luxemburgische Texte bleiben erhalten.
        // Material-Widgets verwenden Deutsch als Fallback.
        final materialLanguage = settings.effectiveLanguage == 'lb'
            ? 'de'
            : settings.effectiveLanguage;

        final darkTheme = _buildTheme(Brightness.dark, oled: isOled);
        return MaterialApp(
          title: SkolaryBrand.appTitle,
          debugShowCheckedModeBanner: false,
          themeMode: themeMode,
          themeAnimationDuration:
              isOled ||
                  settings.reduceMotion ||
                  WidgetsBinding
                      .instance
                      .platformDispatcher
                      .accessibilityFeatures
                      .disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 240),
          theme: _buildTheme(Brightness.light),
          darkTheme: darkTheme,
          locale: Locale(materialLanguage),
          supportedLocales: const [
            Locale('de'),
            Locale('en'),
            Locale('ru'),
            Locale('pl'),
            Locale('tr'),
            Locale('uk'),
          ],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final systemTextScale = media.textScaler.scale(14) / 14;

            return windowsCaptionBuilder(
              context,
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final height = constraints.maxHeight;
                  final scale = settings.uiScale;

                  if (!width.isFinite ||
                      !height.isFinite ||
                      width <= 0 ||
                      height <= 0) {
                    return child ?? const SizedBox.shrink();
                  }

                  final logicalWidth = width / scale;
                  final logicalHeight = height / scale;

                  final scaledMedia = media.copyWith(
                    size: Size(logicalWidth, logicalHeight),
                    padding: media.padding / scale,
                    viewPadding: media.viewPadding / scale,
                    viewInsets: media.viewInsets / scale,
                    systemGestureInsets: media.systemGestureInsets / scale,
                    textScaler: TextScaler.linear(
                      settings.textScale * systemTextScale,
                    ),
                    boldText: settings.boldText || media.boldText,
                    disableAnimations:
                        settings.reduceMotion || media.disableAnimations,
                  );

                  final appContent = MediaQuery(
                    data: scaledMedia,
                    child: PrismPaletteHost(
                      enabled: isOled,
                      palette: darkTheme.extension<JStudiosV073GlassTheme>()!,
                      reduceMotion:
                          settings.reduceMotion || media.disableAnimations,
                      child: child ?? const SizedBox.shrink(),
                    ),
                  );

                  return SizedBox.expand(
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: 0,
                        minHeight: 0,
                        maxWidth: double.infinity,
                        maxHeight: double.infinity,
                        child: Transform.scale(
                          alignment: Alignment.topLeft,
                          scale: scale,
                          child: SizedBox(
                            width: logicalWidth,
                            height: logicalHeight,
                            child: appContent,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              uiScale: settings.uiScale,
            );
          },
          home: ManagerHome(
            settings: settings,
            texts: texts,
            user: user,
            profile: profile,
            onSaveProfile: onSaveProfile,
            profileStatus: profileStatus,
            onSignOut: onSignOut,
            profilePhoto: profilePhoto,
            onOpenProfile: onOpenProfile,
            onEditFullProfile: onEditFullProfile,
            privateWebSyncInspect: privateWebSyncInspect,
            privateWebReceive: privateWebReceive,
            revisionSync: revisionSync,
            revisionOnly: revisionOnly,
            overviewRepository: overviewRepository,
            prepareRevision: prepareRevision,
            onProductMetric: onProductMetric,
            analyticsChoice: analyticsChoice,
          ),
        );
      },
    );
  }

  /// Same visual tokens for the offline diagnostics widget harness.
  ThemeData buildDiagnosticsOledTheme() =>
      _buildTheme(Brightness.dark, oled: true);

  ThemeData _buildTheme(Brightness brightness, {bool oled = false}) =>
      buildThemeForSettings(settings, brightness, oled: oled);

  static ThemeData buildThemeForSettings(
    AppSettingsController settings,
    Brightness brightness, {
    bool oled = false,
  }) {
    final preset = settings.oledPresetIndex < 0
        ? JStudiosV075ColorPair.presets.first
        : JStudiosV075ColorPair.presets[settings.oledPresetIndex];
    final glassTokens = JStudiosV073GlassTheme(
      base: settings.oledGlassColor,
      accent: settings.oledAccentColor,
      blurStrength: settings.glassBlur,
      blurEnabled: settings.glassEnabled,
      reflectance: preset.reflectance,
      edge: preset.edge,
      surface: preset.surface,
    );
    var colors = ColorScheme.fromSeed(
      seedColor: settings.accentColor,
      brightness: brightness,
    );

    if (oled) {
      colors = colors.copyWith(
        surface: Colors.black,
        surfaceDim: Colors.black,
        surfaceBright: Colors.black,
        surfaceContainerLowest: Colors.black,
        surfaceContainerLow: glassTokens.low,
        surfaceContainer: glassTokens.glass,
        surfaceContainerHigh: glassTokens.high,
        surfaceContainerHighest: glassTokens.high,
        primary: glassTokens.accent,
        onPrimary: glassTokens.onAccent,
        primaryContainer: glassTokens.selected,
        onPrimaryContainer: const Color(0xFFE7F0FF),
        outline: glassTokens.outline,
        outlineVariant: glassTokens.subtleOutline,
      );
    }

    final String? fontFamily;

    // Native system typography. Retain the old persisted setting for
    // backward compatibility, but no longer expose a redundant switch.
    if (defaultTargetPlatform == TargetPlatform.windows) {
      fontFamily = 'Segoe UI';
    } else {
      fontFamily = null;
    }

    var theme = ThemeData(
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      useMaterial3: true,
      colorScheme: colors,
      extensions: [glassTokens],
      fontFamily: fontFamily,
      visualDensity: settings.compactMode
          ? VisualDensity.compact
          : VisualDensity.standard,
      scaffoldBackgroundColor: oled ? OledDesign.background : null,
      canvasColor: oled ? OledDesign.background : null,
      dividerTheme: oled
          ? DividerThemeData(
              color: glassTokens.subtleOutline,
              thickness: 1,
              space: 1,
            )
          : null,
      appBarTheme: AppBarTheme(
        backgroundColor: oled ? OledDesign.background : null,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: oled ? OledDesign.background : null,
        indicatorColor: oled ? OledDesign.background : null,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: oled ? OledDesign.background : null,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: oled ? OledDesign.background : null,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: oled ? glassTokens.low : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(
            color: oled ? glassTokens.outline : colors.outlineVariant,
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: oled ? glassTokens.low : null,
        modalBackgroundColor: oled ? glassTokens.low : null,
        shape: oled
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
                side: BorderSide(color: glassTokens.outline),
              )
            : null,
      ),
      cardTheme: CardThemeData(
        color: oled ? glassTokens.low : null,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(settings.compactMode ? 22 : 28),
          side: BorderSide(
            color: oled
                ? glassTokens.outline
                : colors.outlineVariant.withValues(alpha: 0.45),
            width: oled ? 1.15 : 1,
          ),
        ),
      ),
      chipTheme: oled
          ? ChipThemeData(
              backgroundColor: glassTokens.low,
              selectedColor: glassTokens.high,
              disabledColor: glassTokens.low,
              side: BorderSide(color: glassTokens.outline),
              checkmarkColor: colors.primary,
            )
          : null,
    );

    if (settings.boldText) {
      theme = theme.copyWith(textTheme: _boldTextTheme(theme.textTheme));
    }

    return theme;
  }

  static TextTheme _boldTextTheme(TextTheme source) {
    TextStyle? makeBold(TextStyle? style) {
      if (style == null) return null;

      final weight = style.fontWeight?.value ?? 400;
      final nextWeight = (weight + 200).clamp(100, 900).toInt();

      return style.copyWith(fontWeight: FontWeight(nextWeight));
    }

    return source.copyWith(
      displayLarge: makeBold(source.displayLarge),
      displayMedium: makeBold(source.displayMedium),
      displaySmall: makeBold(source.displaySmall),
      headlineLarge: makeBold(source.headlineLarge),
      headlineMedium: makeBold(source.headlineMedium),
      headlineSmall: makeBold(source.headlineSmall),
      titleLarge: makeBold(source.titleLarge),
      titleMedium: makeBold(source.titleMedium),
      titleSmall: makeBold(source.titleSmall),
      bodyLarge: makeBold(source.bodyLarge),
      bodyMedium: makeBold(source.bodyMedium),
      bodySmall: makeBold(source.bodySmall),
      labelLarge: makeBold(source.labelLarge),
      labelMedium: makeBold(source.labelMedium),
      labelSmall: makeBold(source.labelSmall),
    );
  }
}

class ManagerHome extends StatefulWidget {
  const ManagerHome({
    super.key,
    required this.settings,
    AppStrings? texts,
    this.user,
    this.profile,
    this.profileStatus = ProfileUiMessage.photoLocal,
    this.onSaveProfile,
    this.onSignOut,
    this.profilePhoto,
    this.onOpenProfile,
    this.onEditFullProfile,
    this.privateWebSyncInspect,
    this.privateWebReceive,
    this.revisionSync,
    this.revisionOnly = false,
    this.overviewRepository,
    this.prepareRevision,
    this.onProductMetric,
    this.analyticsChoice,
  }) : texts = texts ?? const AppStrings('de');

  final AppSettingsController settings;
  final AppStrings texts;
  final MicrosoftUser? user;
  final LocalUserProfile? profile;
  final ProfileUiMessage profileStatus;
  final Future<void> Function(LocalUserProfile)? onSaveProfile;
  final VoidCallback? onSignOut;
  final Uint8List? profilePhoto;
  final void Function(BuildContext, bool)? onOpenProfile;
  final Future<void> Function(BuildContext, [ProfileField?])? onEditFullProfile;
  final Future<PrivateWebSyncInspection> Function()? privateWebSyncInspect;
  final PrivateWebReceiveRunner? privateWebReceive;
  final RevisionSyncSessionController? revisionSync;
  final bool revisionOnly;
  final JStudiosSchoolRepository? overviewRepository;
  final Future<void> Function()? prepareRevision;
  final ValueChanged<ProductMetric>? onProductMetric;
  final ProductAnalyticsChoiceController? analyticsChoice;

  @override
  State<ManagerHome> createState() => _ManagerHomeState();
}

class _ManagerHomeState extends State<ManagerHome> {
  final _brandSession = SkolaryWordmarkSession();
  // The navigation rail and dock host their content in different trees.
  final _settingsSwitcher = GlobalKey();
  int selectedIndex = 0;
  final List<int> _moduleHistory = [];
  String _calendarFromDashboard = 'calendar';
  String _calendarRecordsFilter = 'all';
  bool _editOverview = false;
  bool _moduleSwipeAllowed = false;

  bool get _canSwipeModule {
    final route = ModalRoute.of(context);
    return !_editGate.blocksModuleSwipe &&
        route?.isCurrent == true &&
        !route!.willHandlePopInternally;
  }

  double _horizontalSwipeDistance = 0;
  int _pageSlideDirection = 1;
  final ValueNotifier<DateTime> _calendarDay = ValueNotifier(DateTime.now());
  // One controller owns the Dock state across the Scaffold AppBar and body.
  final ValueNotifier<bool> _railCollapsed = ValueNotifier<bool>(false);
  JStudiosV074ExcusePrefill? _excuseFromAbsence;
  JStudiosV080SyncCoordinator? _syncCenter;
  int _lastSyncRevision = 0;
  late bool _revisionMode;
  RevisionSyncSessionController? _revisionCenter;
  int _lastRevisionRefresh = 0;
  late final _editGate = WorkspaceEditGate(
    canBegin: () =>
        mounted &&
        !_preparingRevision &&
        !(_syncCenter?.exclusive ?? false) &&
        !(_revisionCenter?.exclusive ?? false) &&
        !(_webReceive?.busy ?? false),
    onIdle: _retryWorkspaceSync,
  );

  bool _canApplySchoolData() =>
      mounted &&
      !_editGate.active &&
      !_preparingRevision &&
      ModalRoute.of(context)?.isCurrent == true;

  void _retryWorkspaceSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_canApplySchoolData()) return;
      _revisionCenter?.onOverviewEntered();
      _syncCenter?.onOverviewEntered();
      _webReceive?.check();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _revisionRefresh() {
    final revision = _revisionCenter?.revision ?? 0;
    if (mounted && revision != _lastRevisionRefresh) {
      setState(() => _lastRevisionRefresh = revision);
    }
  }

  void _releaseRevisionCenter() {
    final center = _revisionCenter;
    _revisionCenter = null;
    center?.removeListener(_revisionRefresh);
    center?.setImportGate(null);
    center?.revoke();
  }

  PrivateWebReceiveCoordinator? _webReceive;
  int _lastWebRevision = 0;
  void _webRefresh() {
    final revision = _webReceive?.revision ?? 0;
    if (mounted && revision != _lastWebRevision) {
      setState(() => _lastWebRevision = revision);
    }
  }

  void _syncRefresh() {
    final revision = _syncCenter?.revision ?? 0;
    if (mounted && revision != _lastSyncRevision) {
      setState(() {
        _lastSyncRevision = revision;
      });
    }
  }

  bool _preparingRevision = false;

  Future<void> _prepareRevision() async {
    final prepare = widget.prepareRevision;
    final user = widget.user;
    if (_revisionMode ||
        _preparingRevision ||
        prepare == null ||
        user == null) {
      return;
    }
    setState(() => _preparingRevision = true);
    final t = ShellStrings(widget.settings.effectiveLanguage);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t(ShellMessage.prepareRevision)),
          content: Text(t(ShellMessage.prepareBody)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(widget.texts('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t(ShellMessage.prepare)),
            ),
          ],
        ),
      );
      if (!mounted ||
          accepted != true ||
          widget.user != user ||
          _revisionMode) {
        return;
      }
      final native = _syncCenter;
      final web = _webReceive;
      final drained = kIsWeb
          ? await (web?.suspendForRevision() ?? Future.value(false))
          : await (native?.suspendForRevision() ?? Future.value(false));
      if (!mounted || widget.user != user) return;
      if (!drained) throw StateError('Legacy sync not drained.');
      setState(() {
        _revisionMode = true;
        _syncCenter?.removeListener(_syncRefresh);
        _syncCenter?.dispose();
        _syncCenter = null;
        _webReceive?.removeListener(_webRefresh);
        _webReceive?.dispose();
        _webReceive = null;
      });
      await prepare();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(t(ShellMessage.prepared))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(t(ShellMessage.prepareFailed))));
      }
    } finally {
      if (mounted) setState(() => _preparingRevision = false);
    }
  }

  void _setSyncUser(MicrosoftUser? user) {
    if (_revisionMode) {
      if (_revisionCenter?.matches(user) != true) _releaseRevisionCenter();
      return;
    }
    _syncCenter?.removeListener(_syncRefresh);
    _syncCenter?.dispose();
    _syncCenter = user == null || kIsWeb
        ? null
        : JStudiosV080SyncCoordinator(
            user: user,
            canAutoImport: _canApplySchoolData,
            onAnalyticsResult: widget.onProductMetric == null
                ? null
                : (ok) => widget.onProductMetric?.call(
                    ok ? ProductMetric.syncOk : ProductMetric.syncError,
                  ),
          );
    _webReceive?.removeListener(_webRefresh);
    _webReceive?.dispose();
    final runner = widget.privateWebReceive;
    _webReceive = runner == null || user == null || !kIsWeb
        ? null
        : PrivateWebReceiveCoordinator(
            run: runner,
            onAnalyticsResult: widget.onProductMetric == null
                ? null
                : (ok) => widget.onProductMetric?.call(
                    ok ? ProductMetric.syncOk : ProductMetric.syncError,
                  ),
            startEnabled:
                widget.settings.privateWebReceiveEnabled ??
                JStudiosAppVersion.privateWebSilentReceive,
            canImport: _canApplySchoolData,
          );
    _lastWebRevision = 0;
    _webReceive?.addListener(_webRefresh);
    final receive = _webReceive;
    if (receive != null && receive.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            identical(receive, _webReceive) &&
            _canApplySchoolData()) {
          receive.check();
        }
      });
    }
    _lastSyncRevision = _syncCenter?.revision ?? 0;
    _syncCenter?.addListener(_syncRefresh);
  }

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_ensureVisibleSelection);
    final offered = widget.revisionSync;
    _revisionMode = widget.revisionOnly || offered != null;
    if (offered != null) {
      if (offered.active && offered.matches(widget.user)) {
        _revisionCenter = offered;
        offered.setImportGate(_canApplySchoolData);
        offered.addListener(_revisionRefresh);
      } else {
        offered.revoke();
      }
    }
    _setSyncUser(widget.user);
  }

  @override
  void didUpdateWidget(covariant ManagerHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_revisionMode &&
        (widget.revisionOnly || widget.revisionSync != null)) {
      // A late request cannot hot-switch an active legacy session. Disable
      // it immediately and require a fresh authenticated shell to attach.
      _revisionMode = true;
      _syncCenter?.removeListener(_syncRefresh);
      _syncCenter?.dispose();
      _syncCenter = null;
      _webReceive?.removeListener(_webRefresh);
      _webReceive?.dispose();
      _webReceive = null;
      widget.revisionSync?.revoke();
    }
    if (!identical(oldWidget.revisionSync, widget.revisionSync)) {
      _releaseRevisionCenter();
      widget.revisionSync?.revoke();
    }
    if (oldWidget.user?.id != widget.user?.id ||
        oldWidget.user?.tenantId != widget.user?.tenantId) {
      _moduleHistory.clear();
      _setSyncUser(widget.user);
    }
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings.removeListener(_ensureVisibleSelection);
      widget.settings.addListener(_ensureVisibleSelection);
    }
    if (!widget.settings.isNavigationEnabled(navigationIds[selectedIndex])) {
      selectedIndex = 0;
    }
  }

  void _ensureVisibleSelection() {
    if (!mounted) return;
    if (!widget.settings.isNavigationEnabled(navigationIds[selectedIndex])) {
      setState(() {
        selectedIndex = 0;
        _pageSlideDirection = -1;
      });
    }
  }

  Future<void> _pickCalendarDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _calendarDay.value,
      firstDate: DateTime(2010),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      _calendarDay.value = picked;
    }
  }

  @override
  void dispose() {
    _releaseRevisionCenter();
    widget.settings.removeListener(_ensureVisibleSelection);
    _editGate.close();
    _calendarDay.dispose();
    _railCollapsed.dispose();
    _syncCenter?.removeListener(_syncRefresh);
    _syncCenter?.dispose();
    _webReceive?.removeListener(_webRefresh);
    _webReceive?.dispose();
    super.dispose();
  }

  static const icons = [
    Icons.dashboard_outlined,
    Icons.school_outlined,
    Icons.event_busy_outlined,
    Icons.analytics_outlined,
    Icons.tune_outlined,
    Icons.settings_outlined,
    Icons.draw_outlined,
    Icons.assignment_turned_in_outlined,
  ];

  List<String> get titles => [
    widget.texts('dashboard'),
    widget.texts('grades'),
    widget.texts('attendance'),
    widget.texts('report'),
    widget.texts('subjects'),
    widget.texts('settings'),
    ExcuseStrings(widget.settings.effectiveLanguage)(
      ExcuseMessage.settingsTitle,
    ),
    AssessmentUiStrings(widget.settings.effectiveLanguage)(
      AssessmentUiMessage.heading,
    ),
  ];

  static const navigationIds = AppSettingsController.navigationModuleIds;

  List<int> get _enabledNavigationOrder => [
    for (final id in widget.settings.enabledNavigationOrder)
      navigationIds.indexOf(id),
  ];

  bool get isOled => widget.settings.themeMode == AppThemeMode.oled;

  // Reuse the ONLY existing excuse module/editor, never a second route.
  // The prefill remains transient and does not update absence status.
  void _createExcuseForAbsence(JStudiosV074ExcusePrefill prefill) {
    if (!widget.settings.isNavigationEnabled('excuses')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ShellStrings(widget.settings.effectiveLanguage)(
              ShellMessage.enableExcuses,
            ),
          ),
        ),
      );
      return;
    }
    _rememberModule(6);
    setState(() {
      _excuseFromAbsence = prefill;
      _pageSlideDirection = 1;
      selectedIndex = 6;
    });
  }

  void _rememberModule(int next) {
    if (next == selectedIndex) return;
    if (_moduleHistory.length >= 64) _moduleHistory.removeAt(0);
    _moduleHistory.add(selectedIndex);
  }

  void _backWithinApp() {
    if ((selectedIndex == 5 || selectedIndex == 0) &&
        ModalRoute.of(context)?.willHandlePopInternally == true) {
      Navigator.of(context).pop();
      return;
    }
    while (_moduleHistory.isNotEmpty) {
      final previous = _moduleHistory.removeLast();
      if (previous != selectedIndex &&
          widget.settings.isNavigationEnabled(navigationIds[previous])) {
        navigateTo(previous, recordHistory: false);
        return;
      }
    }
    if (selectedIndex != 0) navigateTo(0, recordHistory: false);
  }

  void navigateTo(int index, {bool recordHistory = true}) {
    if (index == selectedIndex ||
        index < 0 ||
        index >= navigationIds.length ||
        !widget.settings.isNavigationEnabled(navigationIds[index])) {
      return;
    }
    if (recordHistory) _rememberModule(index);
    if (index == 1) widget.onProductMetric?.call(ProductMetric.grades);
    final order = _enabledNavigationOrder;
    final previous = order.indexOf(selectedIndex);
    final next = order.indexOf(index);
    setState(() {
      _pageSlideDirection = next < previous ? -1 : 1;
      selectedIndex = index;
      // Manual module navigation starts a fresh form, never silently reuses
      // an older absence handoff.
      _excuseFromAbsence = null;
      if (index == 2) {
        // Pill navigation opens the normal timetable. Metric shortcuts
        // may override this to jump directly into an absence subcategory.
        _calendarFromDashboard = 'calendar';
        _calendarRecordsFilter = 'all';
      }
    });
    // Inline edit leases already retry deferred imports when released.
    // Only the overview needs an additional freshness check on navigation.
    if (index == 0 ||
        _webReceive?.result?.status == PrivateWebReceiveStatus.paused ||
        _syncCenter?.status == JStudiosV080SyncStatus.cloudPending) {
      _retryWorkspaceSync();
    }
  }

  /// Swipes follow the user's pinned module order, then remaining modules.
  /// Descendant horizontal scrolling controls keep their own gesture arena.
  void _openOverviewMetric(String destination) {
    switch (destination) {
      case 'excuses':
        if (widget.settings.isNavigationEnabled('excuses')) navigateTo(6);
        return;
      case 'grades':
        navigateTo(1);
        return;
      case 'reports':
        navigateTo(3);
        return;
      case 'subjects':
        navigateTo(4);
        return;
      case 'absences':
      case 'unexcused':
        if (!widget.settings.isNavigationEnabled('calendar')) return;
        navigateTo(2);
        setState(() {
          _calendarFromDashboard = 'records';
          _calendarRecordsFilter = destination == 'unexcused'
              ? 'unexcused'
              : 'all';
        });
        return;
    }
  }

  void _navigateBySwipe(int delta) {
    final order = _enabledNavigationOrder;
    final index = order.indexOf(selectedIndex);
    if (index < 0 || index + delta < 0 || index + delta >= order.length) {
      return;
    }
    navigateTo(order[index + delta]);
  }

  // Beide Titelbestandteile verwenden dieselbe Textgrundlinie.

  String _flag() {
    final country = widget.profile?.country ?? 'DE';
    final label = europeanCountries[country] ?? '🇩🇪';
    return label.split(' ').first;
  }

  Future<void> _editProfile([ProfileField? field]) async {
    final full = widget.onEditFullProfile;
    if (full != null) {
      await full(context, field);
      return;
    }
    final profile = widget.profile;
    final save = widget.onSaveProfile;

    if (profile == null || save == null) {
      _showLocalProfileInfo();
      return;
    }

    final nameController = TextEditingController(text: profile.displayName);

    final bioController = TextEditingController(text: profile.biography);

    var country = profile.country;

    final result = await showDialog<LocalUserProfile>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(
                ProfileUiStrings(widget.settings.effectiveLanguage)(
                  ProfileUiMessage.edit,
                ),
              ),
              content: SizedBox(
                width: 430,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: nameController,
                        maxLength: 40,
                        decoration: InputDecoration(
                          labelText: ProfileUiStrings(
                            widget.settings.effectiveLanguage,
                          )(ProfileUiMessage.displayName),
                          prefixIcon: const Icon(Icons.badge_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: bioController,
                        maxLength: 200,
                        maxLines: 3,
                        decoration: InputDecoration(
                          labelText: ProfileUiStrings(
                            widget.settings.effectiveLanguage,
                          )(ProfileUiMessage.biography),
                          prefixIcon: const Icon(Icons.description_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey(country),
                        initialValue: country,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: ProfileUiStrings(
                            widget.settings.effectiveLanguage,
                          )(ProfileUiMessage.flag),
                          prefixIcon: Padding(
                            padding: const EdgeInsets.all(9),
                            child: europeanCountries.containsKey(country)
                                ? JStudiosFlag(code: country, size: 28)
                                : const Icon(Icons.public_outlined),
                          ),
                        ),
                        items: [
                          for (final item in europeanCountries.entries)
                            DropdownMenuItem(
                              value: item.key,
                              child: Text(
                                jstudiosCountryName(
                                  item.key,
                                  language: widget.settings.effectiveLanguage,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => country = value);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        ShellStrings(widget.settings.effectiveLanguage)(
                          ShellMessage.profileLocal,
                        ),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(widget.texts('cancel')),
                ),
                FilledButton(
                  onPressed: () {
                    final name = nameController.text.trim();
                    if (name.isEmpty) return;

                    Navigator.pop(
                      dialogContext,
                      LocalUserProfile(
                        displayName: name,
                        biography: bioController.text.trim(),
                        country: country,
                      ),
                    );
                  },
                  child: Text(
                    ProfileUiStrings(widget.settings.effectiveLanguage)(
                      ProfileUiMessage.save,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    nameController.dispose();
    bioController.dispose();

    if (result != null) {
      await save(result);
    }
  }

  void _showLocalProfileInfo() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.texts('profile')),
        content: Text(widget.texts('profileHint')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(widget.texts('close')),
          ),
        ],
      ),
    );
  }

  Future<void> _showProfileMenu() async {
    final user = widget.user;

    if (user == null) {
      _showLocalProfileInfo();
      return;
    }

    final action = await showSkolaryFloatingSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: CircleAvatar(child: Text(_flag())),
                title: Text(widget.profile?.displayName ?? user.displayName),
                subtitle: Text(user.email),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(
                  ShellStrings(widget.settings.effectiveLanguage)(
                    ShellMessage.editProfile,
                  ),
                ),
                onTap: () => Navigator.pop(context, 'edit'),
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: Text(
                  ShellStrings(widget.settings.effectiveLanguage)(
                    ShellMessage.logout,
                  ),
                ),
                onTap: () => Navigator.pop(context, 'logout'),
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted) return;

    if (action == 'edit') {
      await _editProfile();
    } else if (action == 'logout') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            ShellStrings(widget.settings.effectiveLanguage)(
              ShellMessage.logoutQuestion,
            ),
          ),
          content: Text(
            ShellStrings(widget.settings.effectiveLanguage)(
              ShellMessage.logoutLocal,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(widget.texts('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                ShellStrings(widget.settings.effectiveLanguage)(
                  ShellMessage.logout,
                ),
              ),
            ),
          ],
        ),
      );

      if (confirmed == true) {
        widget.onSignOut?.call();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        widget.settings.reduceMotion ||
        MediaQuery.of(context).disableAnimations;

    final moreLabel = switch (widget.settings.effectiveLanguage) {
      'de' => 'Mehr',
      'en' => 'More',
      'lb' => 'Méi',
      'ru' => 'Ещё',
      'pl' => 'Więcej',
      'tr' => 'Daha Fazla',
      'uk' => 'Більше',
      _ => 'More',
    };

    final navigation = JStudiosV040Navigation(
      brandSession: _brandSession,
      language: widget.settings.effectiveLanguage,
      glassEnabled: widget.settings.glassEnabled,
      glassOpacity: widget.settings.glassOpacity,
      glassBlur: widget.settings.glassBlur,
      titles: titles,
      icons: icons,
      selectedIndex: selectedIndex,
      pinnedIndices: [
        for (final id in widget.settings.pinnedNavigation)
          if (widget.settings.isNavigationEnabled(id))
            navigationIds.indexOf(id),
      ],
      enabledIndices: _enabledNavigationOrder,
      onSelect: navigateTo,
      calendarDaySelection: _calendarDay,
      onCalendarPickDate: () => _pickCalendarDate(),
      profilePhoto: widget.profilePhoto,
      profileLabel: widget.texts('profile'),
      profileName:
          widget.profile?.displayName ?? widget.user?.displayName ?? 'JStudios',
      moreLabel: moreLabel,
      openNavigationLabel: ShellStrings(widget.settings.effectiveLanguage)(
        ShellMessage.openNavigation,
      ),
      previousWeekLabel: JStudiosV070Strings.text(
        widget.settings.effectiveLanguage,
        'previousWeek',
      ),
      nextWeekLabel: JStudiosV070Strings.text(
        widget.settings.effectiveLanguage,
        'nextWeek',
      ),
      pickDateLabel: JStudiosV070Strings.text(
        widget.settings.effectiveLanguage,
        'chooseDate',
      ),
      showDeveloperBadge:
          JStudiosAppVersion.developerBadge ||
          (widget.user != null && AccessControl.isAdmin(widget.user!)),
      oled: isOled,
      reduceMotion: reduceMotion,
      railCollapseController: _railCollapsed,
      syncBadge: _revisionCenter != null
          ? RevisionSyncBadge(
              center: _revisionCenter!,
              language: widget.settings.effectiveLanguage,
              onPressed: () => navigateTo(5),
            )
          : _syncCenter != null
          ? JStudiosV080SyncBadge(
              center: _syncCenter!,
              language: widget.settings.effectiveLanguage,
            )
          : _webReceive == null || !JStudiosAppVersion.privateWebSilentReceive
          ? null
          : PrivateWebReceiveBadge(
              center: _webReceive!,
              language: widget.settings.effectiveLanguage,
              onPressed: () => navigateTo(5),
            ),
      onProfileTap: () {
        final callback = widget.onOpenProfile;

        if (callback != null) {
          final width = MediaQuery.sizeOf(context).width;
          callback(context, width >= 1000);
        } else {
          _showProfileMenu();
        }
      },
      content: AnimatedSwitcher(
        key: _settingsSwitcher,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 210),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          // Incoming content enters from the selected navigation direction;
          // outgoing content moves away in the opposite direction.
          final incoming = child.key == ValueKey(selectedIndex);
          final offset = incoming
              ? Offset(_pageSlideDirection * 0.075, 0)
              : Offset(-_pageSlideDirection * 0.075, 0);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(begin: offset, end: Offset.zero).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
              child: child,
            ),
          );
        },
        // A data refresh may recreate the existing page, but must not
        // animate it as though the user selected another destination.
        child: KeyedSubtree(
          key: ValueKey(selectedIndex),
          child: RepaintBoundary(
            key: const {1, 3, 4, 5, 6}.contains(selectedIndex)
                ? ValueKey('module-stable-$selectedIndex')
                : ValueKey(
                    'module-$selectedIndex-sync-${_syncCenter?.revision ?? 0}'
                    '${_webReceive == null ? "" : "-web-${_webReceive!.revision}"}'
                    '${_revisionCenter == null ? "" : "-revision-${_revisionCenter!.revision}"}',
                  ),
            child: GestureDetector(
              key: const ValueKey('v075-module-swipe'),
              behavior: HitTestBehavior.translucent,
              onHorizontalDragDown: (details) {
                final media = MediaQuery.of(context);
                final edge = media.systemGestureInsets;
                final x = details.globalPosition.dx;
                _moduleSwipeAllowed =
                    _canSwipeModule &&
                    x > edge.left &&
                    x < media.size.width - edge.right;
              },
              onHorizontalDragStart: (_) => _horizontalSwipeDistance = 0,
              onHorizontalDragUpdate: (details) =>
                  _horizontalSwipeDistance += details.primaryDelta ?? 0,
              onHorizontalDragEnd: (details) {
                final direction = JStudiosV075SwipePolicy.direction(
                  distance: _horizontalSwipeDistance,
                  velocity: details.primaryVelocity ?? 0,
                );
                if (direction != null &&
                    _moduleSwipeAllowed &&
                    _canSwipeModule) {
                  _navigateBySwipe(direction);
                }
              },
              onHorizontalDragCancel: () => _horizontalSwipeDistance = 0,
              child: WorkspaceEditScope(gate: _editGate, child: _buildPage()),
            ),
          ),
        ),
      ),
    );
    // Dialogs and pushed routes retain Navigator's normal back behavior.
    // The Android root route must navigate within the shell, not exit.
    final signatureSync = context
        .getInheritedWidgetOfExactType<SignatureV3Scope>()
        ?.notifier;
    final legacySignatureSync = context
        .getInheritedWidgetOfExactType<SignatureSyncScope>()
        ?.notifier;
    final user = widget.user;
    final settings = widget.settings;
    final nativeSync = _syncCenter;
    final revisionSync = _revisionCenter;
    final revisionMode = _revisionMode;
    // Local-only is deliberate: no school sync writer exists to drain.
    // Never revive the legacy coordinator to perform an update.
    final localOnly =
        revisionMode &&
        widget.revisionOnly &&
        widget.revisionSync == null &&
        revisionSync == null &&
        nativeSync == null;

    Future<OtaPreparedWorkspace?> prepareUpdate(
      bool Function() stillSafe,
      Future<bool> Function() verify,
    ) async {
      if (kIsWeb ||
          user == null ||
          AccessControl.isAdmin(user) !=
              const bool.fromEnvironment('SKOLARY_OWNER_OTA_ENABLED') ||
          (revisionMode
              ? revisionSync == null && !localOnly
              : nativeSync == null) ||
          (JStudiosAppVersion.signatureCloudEnabled &&
              (JStudiosAppVersion.signatureV3Enabled
                  ? signatureSync == null
                  : legacySignatureSync == null))) {
        debugPrint(
          'SKOLARY_OTA workspace_precondition_failed '
          'web=$kIsWeb userPresent=${user != null} '
          'ownerMatch=${user != null && AccessControl.isAdmin(user) == const bool.fromEnvironment('SKOLARY_OWNER_OTA_ENABLED')} '
          'revisionMode=$revisionMode localOnly=$localOnly '
          'schoolSyncPresent=${revisionMode ? revisionSync != null : nativeSync != null} '
          'signatureSyncPresent=${JStudiosAppVersion.signatureV3Enabled ? signatureSync != null : legacySignatureSync != null}',
        );
        return null;
      }
      debugPrint(
        localOnly
            ? 'SKOLARY_OTA workspace_local_only'
            : 'SKOLARY_OTA workspace_with_sync',
      );

      bool safe() =>
          mounted &&
          stillSafe() &&
          identical(widget.user, user) &&
          identical(widget.settings, settings) &&
          !_editGate.active &&
          !_preparingRevision &&
          _revisionMode == revisionMode &&
          (!localOnly ||
              (widget.revisionOnly && widget.revisionSync == null)) &&
          identical(_syncCenter, nativeSync) &&
          identical(_revisionCenter, revisionSync) &&
          !(nativeSync?.conflictDialogOpen ?? false);

      return prepareOtaWorkspace(
        allowNoSyncParticipants:
            localOnly && signatureSync == null && legacySignatureSync == null,
        syncParticipants: [
          if (nativeSync != null) nativeSync.pauseForUpdate,
          if (revisionSync != null) revisionSync.pauseForUpdate,
          if (signatureSync != null) signatureSync.pauseForUpdate,
          if (legacySignatureSync != null) legacySignatureSync.pauseForUpdate,
        ],
        storageParticipants: [
          () => JStudiosSchoolRepository.pauseForUpdate(user.tenantId, user.id),
          settings.pauseForUpdate,
          () => ProfileUpdateActivity.pauseForUpdate(user),
          JStudiosSignatureV3Store.forUser(user).pauseForUpdate,
          JStudiosSignatureVault.forUser(user).pauseForUpdate,
        ],
        stillSafe: safe,
        verifyArtifact: verify,
      );
    }

    if (kIsWeb) {
      final webReceive = _webReceive;
      bool webActive() =>
          mounted &&
          JStudiosAppVersion.pilotWeb &&
          user != null &&
          identical(widget.user, user) &&
          identical(widget.settings, settings) &&
          !_editGate.active &&
          !_preparingRevision &&
          !_revisionMode &&
          webReceive != null &&
          identical(_webReceive, webReceive) &&
          _syncCenter == null &&
          _revisionCenter == null &&
          (!JStudiosAppVersion.signatureCloudEnabled ||
              (JStudiosAppVersion.signatureV3Enabled
                  ? signatureSync != null
                  : legacySignatureSync != null));

      return WebWorkspaceUpdateHost(
        key: ValueKey((user?.tenantId, user?.id)),
        enabled: user != null && JStudiosAppVersion.pilotWeb,
        onAnalyticsResult: widget.onProductMetric == null
            ? null
            : (ok) => widget.onProductMetric?.call(
                ok ? ProductMetric.updateOk : ProductMetric.updateError,
              ),
        analyticsActive: () =>
            mounted &&
            user != null &&
            identical(widget.user, user) &&
            identical(widget.settings, settings),
        language: settings.effectiveLanguage,
        workspaceActive: webActive,
        prepare: (stillSafe, verify) async {
          if (!webActive() || user == null || webReceive == null) return null;
          return prepareOtaWorkspace(
            syncParticipants: [
              webReceive.pauseForUpdate,
              if (signatureSync != null) signatureSync.pauseForUpdate,
              if (legacySignatureSync != null)
                legacySignatureSync.pauseForUpdate,
            ],
            storageParticipants: [
              () => JStudiosSchoolRepository.pauseForUpdate(
                user.tenantId,
                user.id,
              ),
              settings.pauseForUpdate,
              () => ProfileUpdateActivity.pauseForUpdate(user),
              JStudiosSignatureV3Store.forUser(user).pauseForUpdate,
              JStudiosSignatureVault.forUser(user).pauseForUpdate,
            ],
            stillSafe: () => webActive() && stillSafe(),
            verifyArtifact: verify,
          );
        },
        child: navigation,
      );
    }

    const ownerOta = bool.fromEnvironment('SKOLARY_OWNER_OTA_ENABLED');
    final ownerUser = widget.user;
    final isOwner = ownerUser != null && AccessControl.isAdmin(ownerUser);
    final workspace = OtaWorkspaceHost(
      key: ValueKey((widget.user?.tenantId, widget.user?.id)),
      enabled: widget.user != null && (ownerOta ? isOwner : !isOwner),
      onAnalyticsResult: widget.onProductMetric == null
          ? null
          : (ok) => widget.onProductMetric?.call(
              ok ? ProductMetric.updateOk : ProductMetric.updateError,
            ),
      ownerTokenProvider: ownerOta && isOwner
          ? () async {
              if (!mounted ||
                  !identical(widget.user, ownerUser) ||
                  !AccessControl.isAdmin(ownerUser)) {
                throw StateError('Owner workspace changed');
              }
              final auth = MicrosoftAuthService();
              try {
                final token = await auth.admissionAccessTokenFor(ownerUser);
                if (!mounted || !identical(widget.user, ownerUser)) {
                  throw StateError('Owner workspace changed');
                }
                return token;
              } finally {
                auth.dispose();
              }
            }
          : null,
      language: widget.settings.effectiveLanguage,
      safeToNotify: () =>
          mounted &&
          !_editGate.active &&
          !_preparingRevision &&
          !(_syncCenter?.conflictDialogOpen ?? false) &&
          ModalRoute.of(context)?.isCurrent == true,
      prepareWorkspace: prepareUpdate,
      child: navigation,
    );
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return workspace;
    }
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backWithinApp();
      },
      child: workspace,
    );
  }

  // v0.4.9: Share the already-tested Flex engine between all school modules.
  // The complete old module page stays untouched for the flat display.
  Widget _buildPage() {
    final language = widget.settings.effectiveLanguage;
    final u = ShellStrings(language);
    final e = ExcuseStrings(language);
    final a = AssessmentUiStrings(language);
    final dates = CalendarUiStrings(language);
    if (selectedIndex == 6 && widget.user != null) {
      return JStudiosV047FoldSafeForm(
        information: JStudiosV047FormOverview(
          icon: Icons.description_outlined,
          title: e(ExcuseMessage.settingsTitle),
          description: u(ShellMessage.excuseOverview),
          details: _excuseFromAbsence == null
              ? [
                  e(ExcuseMessage.personal),
                  u(ShellMessage.excusePeriod),
                  u(ShellMessage.excuseReasonSignature),
                ]
              : [
                  '${u(ShellMessage.date)}: ${dates.date(_excuseFromAbsence!.day)}',
                  '${u(ShellMessage.absenceMinutes)}: ${_excuseFromAbsence!.netMinutes}',
                  '${a(AssessmentUiMessage.start)}: ${JStudiosV074ExcusePrefill.clock(_excuseFromAbsence!.fromMinute)}',
                  '${a(AssessmentUiMessage.end)}: ${JStudiosV074ExcusePrefill.clock(_excuseFromAbsence!.toMinute)}',
                ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: JStudiosV074Excuses(
            key: ValueKey(
              'excuses-${widget.user!.id}-${_excuseFromAbsence?.day.microsecondsSinceEpoch ?? 0}-${_excuseFromAbsence?.fromMinute ?? 0}',
            ),
            user: widget.user!,
            settings: widget.settings,
            prefill: _excuseFromAbsence,
          ),
        ),
      );
    }
    if (selectedIndex == 7 && widget.user != null) {
      return JStudiosV047FoldSafeForm(
        information: JStudiosV047FormOverview(
          icon: Icons.assignment_turned_in_outlined,
          title: a(AssessmentUiMessage.heading),
          description: u(ShellMessage.assessmentOverview),
          details: [
            u(ShellMessage.assessmentType),
            u(ShellMessage.assessmentDateTime),
            u(ShellMessage.assessmentArchive),
          ],
        ),
        child: JStudiosV074Assessments(
          key: ValueKey('assessments-${widget.user!.id}'),
          user: widget.user!,
          settings: widget.settings,
        ),
      );
    }
    // v0.7.0: read actual per-account SQLite data, never preview placeholders.
    if ((selectedIndex == 0 || selectedIndex == 2) && widget.user != null) {
      final account = widget.user!;
      if (selectedIndex == 0) {
        return JStudiosV060Overview(
          startEditing: _editOverview,
          onEditStarted: () => _editOverview = false,
          repository:
              widget.overviewRepository?.accountScope ==
                  JStudiosSchoolRepository.scopedFileName(
                    account.tenantId,
                    account.id,
                  )
              ? widget.overviewRepository
              : null,
          key: ValueKey(
            'overview-${account.tenantId}-${account.id}-${widget.settings.defaultSemester}',
          ),
          user: account,
          settings: widget.settings,
          onOpenModule: _openOverviewMetric,
          syncStatus: _webReceive == null
              ? null
              : PrivateWebReceiveNotice(
                  center: _webReceive!,
                  language: widget.settings.effectiveLanguage,
                ),
          syncRevision: _lastWebRevision,
          onSyncRefresh: _webReceive?.syncNow,
        );
      }
      return JStudiosV070Calendar(
        key: ValueKey(
          'calendar-${account.tenantId}-${account.id}-${widget.settings.defaultSemester}',
        ),
        user: account,
        settings: widget.settings,
        weekSelection: _calendarDay,
        initialView: _calendarFromDashboard,
        onProductMetric: widget.onProductMetric,
        initialRecordsFilter: _calendarRecordsFilter,
        onCreateExcuse: _createExcuseForAbsence,
        initializeDefaultTemplateOnOpen: !kIsWeb,
      );
    }
    // v0.5.0: Real offline school records. Unauthenticated test/preview
    // modes keep their existing placeholder and never share a database.
    if ((selectedIndex == 1 || selectedIndex == 3 || selectedIndex == 4) &&
        widget.user != null) {
      final account = widget.user!;
      return JStudiosV050SchoolWorkspace(
        syncGeneration: (
          _lastSyncRevision,
          _lastWebRevision,
          _lastRevisionRefresh,
        ),
        key: ValueKey('${account.tenantId}|${account.id}'),
        index: selectedIndex,
        user: account,
        settings: widget.settings,
        texts: widget.texts,
      );
    }
    if (selectedIndex >= 1 && selectedIndex <= 4) {
      return JStudiosV049FlexModule(
        index: selectedIndex,
        settings: widget.settings,
        texts: widget.texts,
        onNavigate: navigateTo,
        fallback: _buildPlainPage(),
      );
    }
    return _buildPlainPage();
  }

  Widget _buildPlainPage() {
    // v0.4.1: Die Uebersicht besitzt jetzt
    // eine eigene adaptive Layout-Komponente.
    if (selectedIndex == 0) {
      return JStudiosV047FlexDashboard(
        settings: widget.settings,
        texts: widget.texts,
        onNavigate: navigateTo,
      );
    }

    // Alle anderen Bereiche behalten ihre
    // bisherige Implementierung.
    // v0.4.8: same settings controls in normal, tabletop and book layouts.
    if (selectedIndex == 5) {
      return SettingsPanel(
        profilePhoto: widget.profilePhoto,
        openSchool: widget.user == null ? null : navigateTo,
        editOverview: widget.user == null
            ? null
            : () {
                _editOverview = true;
                navigateTo(0);
              },
        profileStatus: widget.profileStatus,
        settings: widget.settings,
        texts: widget.texts,
        user: widget.user,
        profile: widget.profile,
        onEditProfile: _editProfile,
        onEditField: _editProfile,
        analyticsChoice: widget.analyticsChoice,
        syncCenter: _syncCenter,
        privateWebSyncInspect: widget.privateWebSyncInspect,
        privateWebReceive: _webReceive,
        revisionMode: _revisionMode,
        revisionSync: _revisionCenter,
        onPrepareRevision:
            !_revisionMode &&
                !_preparingRevision &&
                widget.prepareRevision != null
            ? _prepareRevision
            : null,
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            widget.settings.compactMode ? 16 : 24,
            18,
            widget.settings.compactMode ? 16 : 24,
            150,
          ),
          children: [
            Text(
              titles[selectedIndex],
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 6),
            Text(
              '${SkolaryBrand.fullName} · '
              '${widget.settings.defaultSemester}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 24),
            _buildPlaceholder(),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholder() {
    final t = widget.texts;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
        child: Column(
          children: [
            Icon(
              icons[selectedIndex],
              size: 48,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              '${titles[selectedIndex]} – '
              '${t('comingSoon')}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPanel extends StatelessWidget {
  final Uint8List? profilePhoto;
  final ValueChanged<int>? openSchool;
  final VoidCallback? editOverview;
  const SettingsPanel({
    this.editOverview,
    this.openSchool,
    this.profilePhoto,
    super.key,
    required this.settings,
    required this.texts,
    this.user,
    this.profile,
    this.profileStatus = ProfileUiMessage.photoLocal,
    this.onEditProfile,
    this.onEditField,
    this.syncCenter,
    this.privateWebSyncInspect,
    this.privateWebReceive,
    this.revisionSync,
    this.revisionMode = false,
    this.onPrepareRevision,
    this.analyticsChoice,
  });

  final AppSettingsController settings;
  final AppStrings texts;
  final MicrosoftUser? user;
  final LocalUserProfile? profile;
  final ProfileUiMessage profileStatus;
  final VoidCallback? onEditProfile;
  final ValueChanged<ProfileField>? onEditField;
  final JStudiosV080SyncCoordinator? syncCenter;
  final Future<PrivateWebSyncInspection> Function()? privateWebSyncInspect;
  final PrivateWebReceiveCoordinator? privateWebReceive;
  final RevisionSyncSessionController? revisionSync;
  final bool revisionMode;
  final Future<void> Function()? onPrepareRevision;
  final ProductAnalyticsChoiceController? analyticsChoice;

  bool get isOled => settings.themeMode == AppThemeMode.oled;

  // Eigene Theme-Beschreibungen, damit die von dir
  // korrigierte Sprachdatei nicht geaendert werden muss.
  static const themeDescriptions = <String, Map<String, String>>{
    'de': {
      'system': 'Passt das Design automatisch an die Systemeinstellung an.',
      'light': 'Helle Oberfläche für eine klare Darstellung bei Tageslicht.',
      'dark': 'Dunkle Oberfläche mit sanften Grautönen.',
      'oled': 'Tiefschwarze Oberfläche mit individuellen Glasfarben.',
    },
    'en': {
      'system': 'Automatically follows your system appearance.',
      'light': 'A bright interface for a clean look in daylight.',
      'dark': 'A dark interface with subtle gray surfaces.',
      'oled': 'Deep black with custom glass colors.',
    },
    'lb': {
      'system': 'Den Design passt sech automatesch un d’Systemastellungen un.',
      'light':
          'Eng hell Uewerfläch fir eng kloer Duerstellung bei Dagesliicht.',
      'dark': 'Eng däischter Uewerfläch mat dezente groe Téin.',
      'oled': 'Déifschwaarz Uewerfläch mat eegene Glasfaarwen.',
    },
    'ru': {
      'system': 'Оформление автоматически следует настройкам системы.',
      'light': 'Светлый интерфейс для комфортной работы днём.',
      'dark': 'Тёмный интерфейс с мягкими серыми оттенками.',
      'oled': 'Глубокий чёрный фон с настраиваемыми оттенками стекла.',
    },
    'pl': {
      'system': 'Wygląd automatycznie dostosowuje się do ustawień systemu.',
      'light':
          'Jasny interfejs zapewniający czytelny wygląd w świetle dziennym.',
      'dark': 'Ciemny interfejs z delikatnymi odcieniami szarości.',
      'oled': 'Głęboka czerń z własnymi kolorami szkła.',
    },
    'tr': {
      'system': 'Görünüm otomatik olarak sistem ayarlarını izler.',
      'light': 'Gündüz kullanımına uygun aydınlık arayüz.',
      'dark': 'Yumuşak gri tonlarıyla koyu arayüz.',
      'oled': 'Özel cam renkleriyle simsiyah arka plan.',
    },
    'uk': {
      'system': 'Оформлення автоматично відповідає налаштуванням системи.',
      'light': 'Світлий інтерфейс для комфортної роботи вдень.',
      'dark': 'Темний інтерфейс із м’якими сірими відтінками.',
      'oled': 'Насичений чорний фон із власними відтінками скла.',
    },
  };

  // FIX: "System" fuer das Theme, nicht "Systemsprache".
  String _systemThemeLabel() {
    return switch (settings.effectiveLanguage) {
      'de' => 'System',
      'en' => 'System',
      'lb' => 'System',
      'ru' => 'Система',
      'pl' => 'System',
      'tr' => 'Sistem',
      'uk' => 'Система',
      _ => 'System',
    };
  }

  String _themeLabel(AppThemeMode mode) {
    return switch (mode) {
      AppThemeMode.system => _systemThemeLabel(),
      AppThemeMode.light => texts('light'),
      AppThemeMode.dark => texts('dark'),
      AppThemeMode.oled => texts('oled'),
    };
  }

  String _themeDescription() {
    return themeDescriptions[settings.effectiveLanguage]?[settings
            .themeMode
            .name] ??
        themeDescriptions['de']![settings.themeMode.name]!;
  }

  // OLED: Aeussere Card-Kontur + innere Kontur.
  // Normales Dark und Light bleiben wie zuvor.
  Widget _toggle(
    String title,
    String? description,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: description == null ? null : Text(description),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _scalePicker(
    BuildContext context,
    List<double> values,
    double selected,
    ValueChanged<double> onChanged,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final value in values)
          ChoiceChip(
            label: Text('${(value * 100).round()} %'),
            selected: (value - selected).abs() < 0.001,
            onSelected: (_) => onChanged(value),
            side: isOled
                ? BorderSide(
                    color: (value - selected).abs() < 0.001
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outline,
                    width: 1,
                  )
                : null,
          ),
      ],
    );
  }

  Future<void> _confirmReset(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(texts('resetTitle')),
        content: Text(texts('resetBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(texts('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(texts('reset')),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await settings.resetSettings();
    }
  }

  String _appearanceSummary(BuildContext context) {
    final mode = settings.themeMode;
    final index = settings.oledPresetIndex;
    final scheme = _themeLabel(mode);
    if (isOled) {
      final design = index >= 0
          ? JStudiosV075ColorPair.presets[index].name
          : [
              settings.oledGlassColor,
              settings.oledAccentColor,
            ].map(JStudiosV073ColorSettings.hex).join(' / ');
      return '$scheme · $design';
    }
    final names = const {
      'de': ['Blau', 'Violett', 'Türkis', 'Orange', 'Pink'],
      'en': ['Blue', 'Purple', 'Teal', 'Orange', 'Pink'],
      'lb': ['Blo', 'Violett', 'Türkis', 'Orange', 'Rosa'],
      'ru': ['Синий', 'Фиолетовый', 'Бирюзовый', 'Оранжевый', 'Розовый'],
      'pl': ['Niebieski', 'Fioletowy', 'Turkusowy', 'Pomarańczowy', 'Różowy'],
      'tr': ['Mavi', 'Mor', 'Turkuaz', 'Turuncu', 'Pembe'],
      'uk': ['Синій', 'Фіолетовий', 'Бірюзовий', 'Помаранчевий', 'Рожевий'],
    }[settings.effectiveLanguage];
    final accent =
        names?.elementAtOrNull(settings.accentIndex) ??
        JStudiosV073ColorSettings.hex(settings.accentColor);
    final effective =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? texts('dark')
        : texts('light');
    return [
      scheme,
      if (mode == AppThemeMode.system) effective,
      accent,
    ].join(' · ');
  }

  String _syncSummary(String language) {
    final shell = ShellStrings(language);
    final t = SyncStrings(language);
    final account = user;
    if (account == null) return shell(ShellMessage.signInFirst);
    final revision = revisionSync;
    if (revisionMode || revision != null) {
      if (revision == null && !JStudiosAppVersion.nativePilotInspection) {
        return t(SyncMessage.nativeNotSetUp);
      }
      if (revision == null || !revision.matches(account)) {
        return shell(
          JStudiosAppVersion.nativePilotInspection
              ? ShellMessage.pilotDisabled
              : ShellMessage.revisionBlocked,
        );
      }
      return RevisionSyncPanel(
        center: revision,
        language: language,
      ).statusLabel();
    }
    final receive = privateWebReceive;
    if (receive != null) {
      return PrivateWebReceivePanel(
        center: receive,
        language: language,
      ).statusLabel();
    }
    final center = syncCenter;
    if (center != null &&
        center.user.tenantId == account.tenantId &&
        center.user.id == account.id) {
      return JStudiosV080StatusPresentation.summary(
        center.result,
        language,
        busy: center.busy,
      );
    }
    if (kIsWeb && privateWebSyncInspect == null) {
      return shell(ShellMessage.webSyncUnavailable);
    }
    return t(
      privateWebSyncInspect == null
          ? SyncMessage.nativeNotSetUp
          : SyncMessage.nativeUnchecked,
    );
  }

  @override
  Widget build(BuildContext context) => SignatureCountBuilder(
    key: ValueKey((user?.tenantId, user?.id)),
    user: user,
    builder: (count, failed, update) => ListenableBuilder(
      listenable: Listenable.merge([
        settings,
        revisionSync,
        privateWebReceive,
        syncCenter,
      ]),
      builder: (context, _) => _catalog(context, count, failed, update),
    ),
  );

  Widget _catalog(
    BuildContext context,
    int? count,
    bool failed,
    ValueChanged<int> update,
  ) {
    // Keep all pre-existing controls, persistence and translated labels.
    final hasUpdates = OtaUpdatePanel.isAvailable(context);
    final language = settings.effectiveLanguage;
    final copy = SettingsCopy.forLanguage(language);
    final design = DesignStrings(language);
    final excuse = ExcuseStrings(language);
    final glass = JStudiosV044GlassControls(settings: settings);
    final profileName =
        [profile?.displayName, user?.displayName, user?.email]
            .whereType<String>()
            .map((name) => name.trim())
            .where((name) => name.isNotEmpty)
            .firstOrNull ??
        texts('localProfile');
    final privacyDescription = [
      JStudiosAppVersion.signatureV3Enabled
          ? texts(
              kIsWeb &&
                      JStudiosAppVersion.privateWebPreview &&
                      !JStudiosAppVersion.stableWebRelease
                  ? 'privateWebHintV3'
                  : 'privateHintV3',
            )
          : kIsWeb && JStudiosAppVersion.privateWebPreview
          ? (ShellStrings(settings.effectiveLanguage)(ShellMessage.webPrivacy))
          : texts('privateHint'),
      ProfileUiStrings(settings.effectiveLanguage)(profileStatus),
    ].join(' ');
    final presets = JStudiosV065GlassPresets.labels(language);
    final navigationLabels = <String>[
      texts('dashboard'),
      texts('grades'),
      JStudiosV070Strings.text(settings.effectiveLanguage, 'timetable'),
      texts('report'),
      texts('subjects'),
      texts('settings'),
      ExcuseStrings(settings.effectiveLanguage)(ExcuseMessage.settingsTitle),
      AssessmentUiStrings(settings.effectiveLanguage)(
        AssessmentUiMessage.heading,
      ),
    ];
    return SettingsBrowser(
      key: ValueKey((user?.tenantId, user?.id)),
      settings: settings,
      texts: texts,
      entries: [
        if (hasUpdates)
          SettingsEntry(
            'updates',
            'Updates',
            Icons.system_update_alt,
            OtaUpdatePanel.statusLabel(context, language),
            [OtaUpdatePanel(language: language)],
            terms: [copy.update],
          ),
        SettingsEntry(
          'profile',
          texts('profile'),
          Icons.person_outline_rounded,
          profileName,
          [
            ListTile(
              key: const ValueKey('settings-edit-full-profile'),
              contentPadding: EdgeInsets.zero,
              leading: InkWell(
                key: const ValueKey("settings-profile-photo"),
                onTap: user == null
                    ? null
                    : onEditField == null
                    ? onEditProfile
                    : () => onEditField!(ProfileField.photo),
                child: CircleAvatar(
                  backgroundImage: profilePhoto == null
                      ? null
                      : MemoryImage(profilePhoto!),
                  child: profilePhoto == null
                      ? const Icon(Icons.person_outline)
                      : null,
                ),
              ),
              title: Text(
                ProfileUiStrings(language)(ProfileUiMessage.displayName),
              ),
              subtitle: Text(profileName),
              onTap: user == null
                  ? null
                  : onEditField == null
                  ? onEditProfile
                  : () => onEditField!(ProfileField.name),
              trailing: user == null ? null : const Icon(Icons.chevron_right),
            ),
            if (profile != null) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: europeanCountries.containsKey(profile!.country)
                    ? JStudiosFlag(code: profile!.country, size: 32)
                    : const Icon(Icons.public_outlined),
                title: Text(ProfileUiStrings(language)(ProfileUiMessage.flag)),
                subtitle: Text(
                  jstudiosCountryName(profile!.country, language: language),
                ),
                onTap: onEditField == null
                    ? onEditProfile
                    : () => onEditField!(ProfileField.country),
                trailing: const Icon(Icons.chevron_right),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notes_rounded),
                title: Text(
                  ProfileUiStrings(language)(ProfileUiMessage.biography),
                ),
                subtitle: Text(
                  profile!.biography.isEmpty
                      ? ShellStrings(language)(ShellMessage.noBio)
                      : profile!.biography,
                ),
                onTap: onEditField == null
                    ? onEditProfile
                    : () => onEditField!(ProfileField.biography),
                trailing: const Icon(Icons.chevron_right),
              ),
            ],
            if (user != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: const Text('Microsoft'),
                subtitle: Text(user!.email),
              ),
          ],
          terms: [
            texts('profileHint'),
            if (user != null) ShellStrings(language)(ShellMessage.editProfile),
          ],
        ),
        SettingsEntry(
          'excuses',
          excuse(ExcuseMessage.settingsTitle),
          Icons.draw_outlined,
          user == null
              ? excuse(ExcuseMessage.signIn)
              : failed
              ? excuse.format(ExcuseMessage.signatureReadError, {
                  'error': 'S01',
                })
              : count == null
              ? '…'
              : signatureSummary(count, language),
          [
            if (user != null)
              JStudiosV074Excuses(
                key: ValueKey(
                  'personal-settings-${user!.tenantId}-${user!.id}',
                ),
                settings: settings,
                user: user!,
                identityOnly: true,
              ),
            const Divider(height: 32),
            Text(
              excuse(ExcuseMessage.signature),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              ExcuseStrings(settings.effectiveLanguage)(
                SignatureTemplates.automatic
                    ? ExcuseMessage.signatureV3SettingsHint
                    : ExcuseMessage.settingsHint,
              ),
            ),
            const SizedBox(height: 12),
            if (user != null)
              JStudiosSignatureSettings(
                onCount: update,
                key: ValueKey(
                  'signature-settings-${user!.tenantId}-${user!.id}',
                ),
                user: user!,
                language: settings.effectiveLanguage,
              )
            else
              Text(
                ExcuseStrings(settings.effectiveLanguage)(ExcuseMessage.signIn),
              ),
          ],
          terms: [
            excuse(
              SignatureTemplates.automatic
                  ? ExcuseMessage.signatureV3SettingsHint
                  : ExcuseMessage.settingsHint,
            ),
            excuse(ExcuseMessage.personal),
            excuse(ExcuseMessage.register),
            excuse(ExcuseMessage.signature),
            copy.signature,
            if (user != null) ...[
              excuse(ExcuseMessage.signatureHint),
              excuse(ExcuseMessage.signatureCloudPortal),
            ],
            'PDF',
          ],
        ),
        SettingsEntry(
          'appearance',
          texts('appearance'),
          Icons.palette_outlined,
          _appearanceSummary(context),
          const [],
          terms: [texts('theme'), copy.colors, glass.label(0)],
        ),
        SettingsEntry(
          'theme',
          copy.theme,
          Icons.contrast_rounded,
          _appearanceSummary(context),
          [
            LayoutBuilder(
              builder: (context, bounds) {
                final columns = bounds.maxWidth >= 520 ? 4 : 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 10,
                  children: [
                    for (final mode in AppThemeMode.values)
                      SizedBox(
                        width: (bounds.maxWidth - 8 * (columns - 1)) / columns,
                        child: ThemeSample(
                          mode: mode,
                          label: _themeLabel(mode),
                          settings: settings,
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: settings.reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              child: Text(
                _themeDescription(),
                key: ValueKey(
                  '${settings.effectiveLanguage}-'
                  '${settings.themeMode.name}',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 22),
            if (!isOled) ...[
              Text(
                texts('accentColor'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (
                    var i = 0;
                    i < AppSettingsController.accentColors.length;
                    i++
                  )
                    Tooltip(
                      message: '${texts('accentColor')} ${i + 1}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(30),
                        onTap: () => settings.setAccent(i),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppSettingsController.accentColors[i],
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: settings.accentIndex == i
                                  ? Theme.of(context).colorScheme.onSurface
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: settings.accentIndex == i
                              ? const Icon(Icons.check, color: Colors.white)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (isOled) JStudiosV073ColorSettings(settings: settings),
          ],
          appearance: true,
          terms: [
            texts('theme'),
            _themeDescription(),
            for (final mode in AppThemeMode.values) _themeLabel(mode),
            'OLED',
            copy.colors,
            texts('accentColor'),
            if (isOled) ...[
              design(DesignMessage.colorsTitle),
              design(DesignMessage.defaultColors),
              design(DesignMessage.accentTitle),
              for (final pair in JStudiosV075ColorPair.presets) pair.name,
              design(DesignMessage.glassTitle),
              'HEX',
            ],
          ],
        ),
        SettingsEntry(
          'glass',
          glass.label(0),
          Icons.blur_on_rounded,
          !settings.glassEnabled
              ? const {
                  "de": "Aus",
                  "en": "Off",
                  "lb": "Aus",
                  "ru": "Выключено",
                  "pl": "Wyłączone",
                  "tr": "Kapalı",
                  "uk": "Вимкнено",
                }[language]!
              : '${(settings.glassOpacity * 100).round()} % · ${settings.glassBlur.round()} px',
          [JStudiosV065GlassPresets(settings: settings), glass],
          appearance: true,
          terms: [
            for (var i = 1; i < 5; i++) glass.label(i),
            copy.blur,
            presets.$1,
            presets.$2,
            presets.$3,
            presets.$4,
          ],
        ),
        SettingsEntry(
          'modules',
          design(DesignMessage.navTitle),
          Icons.view_module_outlined,
          design(DesignMessage.moduleCount).replaceAll(
            '{count}',
            '${settings.enabledNavigationOrder.length}/${AppSettingsController.navigationModuleIds.length}',
          ),
          [
            JStudiosV074NavigationSettings(
              settings: settings,
              ids: const [
                'overview',
                'grades',
                'calendar',
                'report',
                'subjects',
                'settings',
                'excuses',
                'assessments',
              ],
              labels: navigationLabels,
            ),
          ],
          appearance: true,
          terms: [
            design(DesignMessage.sortPins),
            design(DesignMessage.navHint),
            design(DesignMessage.prioritize),
            ...navigationLabels,
          ],
        ),
        SettingsEntry(
          'layout',
          copy.layout,
          Icons.format_size_rounded,
          '${AppStrings.languageNames[language]} · ${(settings.uiScale * 100).round()} %',
          [
            DropdownButtonFormField<String>(
              key: ValueKey(settings.language),
              initialValue: settings.language,
              isExpanded: true,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.language_outlined),
                labelText: texts('language'),
              ),
              items: [
                DropdownMenuItem(
                  value: 'system',
                  child: Text(texts('automatic')),
                ),
                for (final code in AppSettingsController.languages)
                  DropdownMenuItem(
                    value: code,
                    child: Text(AppStrings.languageNames[code] ?? code),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  settings.setLanguage(value);
                }
              },
            ),

            const SizedBox(height: 26),
            Text(
              texts('uiScale'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            _scalePicker(
              context,
              AppSettingsController.uiScales,
              settings.uiScale,
              settings.setUiScale,
            ),
            const SizedBox(height: 10),
            Text(
              texts('uiScaleHint'),
              style: Theme.of(context).textTheme.bodySmall,
            ),

            const SizedBox(height: 26),
            Text(
              texts('textScale'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            _scalePicker(
              context,
              AppSettingsController.textScales,
              settings.textScale,
              settings.setTextScale,
            ),

            const SizedBox(height: 12),
            _toggle(
              texts('boldText'),
              null,
              settings.boldText,
              settings.setBoldText,
            ),
            _toggle(
              texts('compactMode'),
              null,
              settings.compactMode,
              settings.setCompactMode,
            ),
            _toggle(
              texts('reducedMotion'),
              null,
              settings.reduceMotion,
              settings.setReduceMotion,
            ),
          ],
          appearance: true,
          terms: [
            for (final key in [
              'language',
              'uiScale',
              'uiScaleHint',
              'textScale',
              'boldText',
              'compactMode',
              'reducedMotion',
            ])
              texts(key),
            ...AppStrings.languageNames.values,
          ],
        ),
        SettingsEntry(
          'dashboard',
          texts('dashboard'),
          Icons.dashboard_customize_outlined,
          [
            if (settings.showDashboardCards) texts('dashboardCards'),
            if (settings.showQuickActions) texts('quickActions'),
            if (settings.hideGradePreviews) texts('hideGrades'),
          ].join(' · '),
          [
            if (settings.dashboardConflict != null) ...[
              Text(
                SyncStrings(language)(SyncMessage.conflict),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final cloud in [false, true])
                    OutlinedButton(
                      onPressed: () => settings.resolveDashboard(cloud),
                      child: Text(
                        SyncStrings(language)(
                          cloud ? SyncMessage.cloudSnapshot : SyncMessage.local,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (editOverview != null)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(texts('editOverview')),
                onTap: editOverview,
              ),
            _toggle(
              texts('dashboardCards'),
              null,
              settings.showDashboardCards,
              settings.setDashboardCards,
            ),
            _toggle(
              texts('quickActions'),
              null,
              settings.showQuickActions,
              settings.setQuickActions,
            ),
            if (settings.showQuickActions)
              ReorderableListView.builder(
                shrinkWrap: true,
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: settings.dashboard.actions.length,
                onReorderItem: (from, to) {
                  final next = settings.dashboard.actions.toList();
                  final id = next.removeAt(from);
                  next.insert(to, id);
                  settings.setActionOrder(next);
                },
                itemBuilder: (context, index) {
                  final id = settings.dashboard.actions[index];
                  return ListTile(
                    key: ValueKey('quick-order-$id'),
                    dense: true,
                    leading: const Icon(Icons.bolt_outlined),
                    title: Text(texts(id)),
                    trailing: ReorderableDragStartListener(
                      index: index,
                      child: const SizedBox.square(
                        dimension: 48,
                        child: Icon(Icons.drag_handle),
                      ),
                    ),
                  );
                },
              ),
            _toggle(
              texts('hideGrades'),
              texts('privacyHint'),
              settings.hideGradePreviews,
              settings.setHideGrades,
            ),
          ],
          terms: [
            texts('dashboardCards'),
            texts('quickActions'),
            texts('hideGrades'),
            texts('privacyHint'),
          ],
        ),
        SettingsEntry(
          'school',
          texts('school'),
          Icons.school_outlined,
          '${texts('semester')} · ${settings.defaultSemester}',
          [
            Text(
              texts('semester'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey(settings.defaultSemester),
              initialValue: settings.defaultSemester,
              isExpanded: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.calendar_month_outlined),
              ),
              items: [
                for (final semester in AppSettingsController.semesters)
                  DropdownMenuItem(value: semester, child: Text(semester)),
              ],
              onChanged: (value) {
                if (value != null) {
                  settings.setSemester(value);
                }
              },
            ),
            if (openSchool != null) const SizedBox(height: 16),
            if (openSchool != null)
              Wrap(
                runSpacing: 8,
                spacing: 8,
                children: [
                  for (final pair in [
                    (1, 'grades'),
                    (3, 'report'),
                    (4, 'subjects'),
                  ])
                    if (settings.isNavigationEnabled(pair.$2))
                      ActionChip(
                        avatar: Icon(switch (pair.$1) {
                          1 => Icons.school_outlined,
                          3 => Icons.verified_outlined,
                          _ => Icons.book_outlined,
                        }),
                        label: Text(texts(pair.$2)),
                        onPressed: () => openSchool!(pair.$1),
                      ),
                ],
              ),
          ],
          terms: [
            texts('semester'),
            'Semester',
            texts('subjects'),
            texts('grades'),
            texts('report'),
          ],
        ),
        if (user != null)
          SettingsEntry(
            'share',
            const <String, String>{
                  'de': 'Schuldaten teilen',
                  'en': 'Share school data',
                  'lb': 'Schouldaten deelen',
                  'ru': 'Обмен учебными данными',
                  'pl': 'Udostępnianie danych szkolnych',
                  'tr': 'Okul verilerini paylaş',
                  'uk': 'Обмін навчальними даними',
                }[settings.effectiveLanguage] ??
                'Share school data',
            Icons.share_outlined,
            SchoolSharePanel.searchLabels(language).skip(3).take(2).join(' · '),
            [
              SchoolSharePanel(
                key: ValueKey('school-share-${user!.tenantId}-${user!.id}'),
                user: user!,
                language: settings.effectiveLanguage,
              ),
            ],
            terms: SchoolSharePanel.searchLabels(language).toList(),
          ),
        SettingsEntry(
          'sync',
          texts('oneDrive'),
          Icons.cloud_outlined,
          _syncSummary(language),
          [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cloud_outlined),
              title: Text(_syncSummary(language)),
              subtitle: user == null ? null : Text(user!.email),
            ),
            const Divider(height: 24),
            if (!revisionMode && onPrepareRevision != null)
              OutlinedButton.icon(
                onPressed: onPrepareRevision,
                icon: const Icon(Icons.sync_alt),
                label: Text(
                  ShellStrings(settings.effectiveLanguage)(
                    ShellMessage.prepareRevision,
                  ),
                ),
              ),
            if (revisionMode || revisionSync != null) ...[
              if (revisionSync?.matches(user) == true)
                RevisionSyncPanel(
                  center: revisionSync!,
                  language: settings.effectiveLanguage,
                )
              else
                ListTile(
                  leading: const Icon(Icons.cloud_off_outlined),
                  title: Text(_syncSummary(language)),
                ),
            ] else ...[
              if (privateWebReceive != null)
                PrivateWebReceivePanel(
                  center: privateWebReceive!,
                  language: settings.effectiveLanguage,
                  saveEnabled: settings.setPrivateWebReceiveEnabled,
                ),
              if (kIsWeb &&
                  JStudiosAppVersion.privateWebSyncInspection &&
                  user != null &&
                  privateWebSyncInspect != null)
                if (JStudiosAppVersion.stableWebRelease)
                  ExpansionTile(
                    key: const ValueKey('stable-web-sync-diagnostics'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      SyncStrings(settings.effectiveLanguage)(
                        SyncMessage.compareCategories,
                      ),
                    ),
                    children: [
                      PrivateWebSyncInspectionPanel(
                        key: ValueKey(
                          'private-web-inspection-${user!.tenantId}-${user!.id}',
                        ),
                        language: settings.effectiveLanguage,
                        inspect: privateWebSyncInspect!,
                      ),
                    ],
                  )
                else
                  PrivateWebSyncInspectionPanel(
                    key: ValueKey(
                      'private-web-inspection-${user!.tenantId}-${user!.id}',
                    ),
                    language: settings.effectiveLanguage,
                    inspect: privateWebSyncInspect!,
                  )
              else if (kIsWeb)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cloud_off_outlined),
                  title: Text(
                    ShellStrings(settings.effectiveLanguage)(
                      ShellMessage.webSyncUnavailable,
                    ),
                  ),
                )
              else if (user != null)
                JStudiosV080SyncPanel(
                  key: ValueKey('v080-sync-${user!.tenantId}-${user!.id}'),
                  user: user!,
                  language: settings.effectiveLanguage,
                  coordinator: syncCenter,
                )
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cloud_off_outlined),
                  title: Text(
                    ShellStrings(settings.effectiveLanguage)(
                      ShellMessage.signInFirst,
                    ),
                  ),
                ),
            ],
          ],
          terms: [
            'OneDrive',
            'Sync',
            copy.sync,
            if (!revisionMode &&
                revisionSync == null &&
                privateWebReceive != null)
              SyncStrings(language)(
                JStudiosAppVersion.stableWebRelease
                    ? SyncMessage.webSyncAuto
                    : SyncMessage.enableReceive,
              ),
            if (!revisionMode &&
                revisionSync == null &&
                kIsWeb &&
                JStudiosAppVersion.privateWebSyncInspection &&
                privateWebSyncInspect != null &&
                user != null)
              SyncStrings(language)(SyncMessage.compareCategories),
            if (!kIsWeb &&
                user != null &&
                !revisionMode &&
                revisionSync == null)
              for (final key in [
                SyncMessage.nativeLastSync,
                SyncMessage.syncNow,
                SyncMessage.nativeFreshness,
              ])
                SyncStrings(language)(key),
          ],
        ),
        SettingsEntry(
          'privacy',
          texts('privacy'),
          Icons.shield_outlined,
          [texts('backup'), texts('resetSettings')].join(' · '),
          [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.shield_outlined),
              title: Text(texts('privateProfiles')),
              subtitle: Text(privacyDescription),
            ),
            const Divider(color: OledDesign.divider, height: 36, thickness: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(texts('backup')),
              subtitle: Text(
                ShellStrings(settings.effectiveLanguage)(
                  ShellMessage.backupsAvailable,
                ),
              ),
            ),
            if ((!kIsWeb || JStudiosAppVersion.privateWebPreview) &&
                user != null)
              PrivateWebBackupPanel(
                key: ValueKey(
                  'private-web-backup-${user!.tenantId}-${user!.id}',
                ),
                user: user!,
                language: settings.effectiveLanguage,
              ),
            if (kIsWeb && JStudiosAppVersion.privateWebPreview && user != null)
              if (JStudiosAppVersion.stableWebRelease)
                ExpansionTile(
                  key: const ValueKey('stable-web-storage-details'),
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    SyncStrings(settings.effectiveLanguage)(
                      SyncMessage.browserStorage,
                    ),
                  ),
                  children: [
                    PrivateWebStoragePanel(
                      language: settings.effectiveLanguage,
                    ),
                  ],
                )
              else
                PrivateWebStoragePanel(language: settings.effectiveLanguage),
            const Divider(height: 36),
            OutlinedButton.icon(
              onPressed: () => _confirmReset(context),
              icon: const Icon(Icons.restart_alt),
              label: Text(texts('resetSettings')),
            ),
          ],
          terms: [
            texts('privateProfiles'),
            privacyDescription,
            if ((!kIsWeb || JStudiosAppVersion.privateWebPreview) &&
                user != null)
              for (final key in [
                BackupMessage.portabilityTitle,
                BackupMessage.portabilityHint,
                BackupMessage.encryptedTitle,
                BackupMessage.encryptedHint,
                BackupMessage.createBackup,
                BackupMessage.verifyBackup,
                BackupMessage.restore,
              ])
                BackupStrings(language)(key),
            if (kIsWeb && JStudiosAppVersion.privateWebPreview && user != null)
              SyncStrings(language)(SyncMessage.browserStorage),
          ],
        ),
        SettingsEntry(
          'about',
          texts('about'),
          Icons.info_outline_rounded,
          JStudiosAppVersion.release,
          [
            if (analyticsChoice != null)
              AnalyticsSettingsTile(
                controller: analyticsChoice!,
                language: settings.effectiveLanguage,
              ),
            if (LegalReleaseBundle.enabled) ...[
              OutlinedButton.icon(
                key: const ValueKey('oobe-replay-full'),
                onPressed: () async {
                  try {
                    await FirstRunReplay.open(
                      context,
                      language: settings.effectiveLanguage,
                      reduceMotion: settings.reduceMotion,
                    );
                  } catch (_) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          LegalStrings(settings.effectiveLanguage)(
                            LegalMessage.unavailable,
                          ),
                        ),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.restart_alt),
                label: Text(
                  OobeStrings(settings.effectiveLanguage)(OobeMessage.replay),
                ),
              ),
              const SizedBox(height: 12),
            ],
            OutlinedButton.icon(
              key: const ValueKey('oobe-open-guide'),
              onPressed: () => OobeGuide.open(
                context,
                language: settings.effectiveLanguage,
                initialPreset: settings.oledPresetIndex,
                reduceMotion: settings.reduceMotion,
              ),
              icon: const Icon(Icons.explore_outlined),
              label: Text(
                OobeStrings(settings.effectiveLanguage)(OobeMessage.guide),
              ),
            ),
            const SizedBox(height: 20),
            if (MediaQuery.of(context).displayFeatures
                .any((f) => f.type.name == 'fold' || f.type.name == 'hinge'))
              JStudiosV046FoldStatus(language: settings.effectiveLanguage),
            const Divider(height: 28),
            Center(
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/skolary-icon.png',
                      package: kIsWeb ? 'schul_manager_2' : null,
                      width: 80,
                      height: 80,
                      excludeFromSemantics: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    SkolaryBrand.fullName,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  if (SkolaryBrand.betaBuild)
                    const Text(SkolaryBrand.displayName),
                  const Text(JStudiosAppVersion.release),
                  const SizedBox(height: 12),
                  SkolaryAcknowledgementsButton(
                    language: settings.effectiveLanguage,
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ],
          terms: [
            OobeStrings(language)(OobeMessage.guide),
            if (LegalReleaseBundle.enabled)
              OobeStrings(language)(OobeMessage.replay),
            if (analyticsChoice != null) ...[
              copy.analytics,
              AnalyticsChoiceDialog.label(language),
            ],
            copy.licenses,
            'GPL',
            'Skolary',
          ],
        ),
      ],
    );
  }
}
