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
import '../features/settings/flex_settings.dart';
import '../shared/layout/flex_module.dart';
import '../features/school/school_workspace.dart';
import '../features/dashboard/school_overview.dart';
import '../features/timetable/calendar_page.dart';
import '../features/settings/settings_layout.dart';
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
import '../features/settings/school_share_panel.dart';
import '../features/assessments/assessments.dart';
import '../features/settings/navigation_settings.dart';
import '../features/settings/sync_panel.dart';
import '../features/settings/private_web_backup_panel.dart';
import '../features/settings/private_web_storage_panel.dart';
import '../features/settings/private_web_sync_inspection_panel.dart';
import '../features/settings/private_web_receive_panel.dart';
import '../data/sync/private_web_receive_coordinator.dart';
import '../data/sync/private_web_sync_inspector.dart';
import '../data/sync/sync_coordinator.dart';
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
    this.onSaveProfile,
    this.onSignOut,
    this.profilePhoto,
    this.onOpenProfile,
    this.privateWebSyncInspect,
    this.privateWebReceive,
    this.revisionSync,
    this.revisionOnly = false,
    this.prepareRevision,
    this.onProductMetric,
    this.analyticsChoice,
  });

  final AppSettingsController settings;
  final MicrosoftUser? user;
  final LocalUserProfile? profile;
  final Future<void> Function(LocalUserProfile)? onSaveProfile;
  final VoidCallback? onSignOut;
  final Uint8List? profilePhoto;
  final void Function(BuildContext, bool)? onOpenProfile;
  final Future<PrivateWebSyncInspection> Function()? privateWebSyncInspect;
  final PrivateWebReceiveRunner? privateWebReceive;
  final RevisionSyncSessionController? revisionSync;
  final bool revisionOnly;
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

            return LayoutBuilder(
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
            );
          },
          home: ManagerHome(
            settings: settings,
            texts: texts,
            user: user,
            profile: profile,
            onSaveProfile: onSaveProfile,
            onSignOut: onSignOut,
            profilePhoto: profilePhoto,
            onOpenProfile: onOpenProfile,
            privateWebSyncInspect: privateWebSyncInspect,
            privateWebReceive: privateWebReceive,
            revisionSync: revisionSync,
            revisionOnly: revisionOnly,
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
    this.onSaveProfile,
    this.onSignOut,
    this.profilePhoto,
    this.onOpenProfile,
    this.privateWebSyncInspect,
    this.privateWebReceive,
    this.revisionSync,
    this.revisionOnly = false,
    this.prepareRevision,
    this.onProductMetric,
    this.analyticsChoice,
  }) : texts = texts ?? const AppStrings('de');

  final AppSettingsController settings;
  final AppStrings texts;
  final MicrosoftUser? user;
  final LocalUserProfile? profile;
  final Future<void> Function(LocalUserProfile)? onSaveProfile;
  final VoidCallback? onSignOut;
  final Uint8List? profilePhoto;
  final void Function(BuildContext, bool)? onOpenProfile;
  final Future<PrivateWebSyncInspection> Function()? privateWebSyncInspect;
  final PrivateWebReceiveRunner? privateWebReceive;
  final RevisionSyncSessionController? revisionSync;
  final bool revisionOnly;
  final Future<void> Function()? prepareRevision;
  final ValueChanged<ProductMetric>? onProductMetric;
  final ProductAnalyticsChoiceController? analyticsChoice;

  @override
  State<ManagerHome> createState() => _ManagerHomeState();
}

class _ManagerHomeState extends State<ManagerHome> {
  final _brandSession = SkolaryWordmarkSession();
  int selectedIndex = 0;
  final List<int> _moduleHistory = [];
  String _calendarFromDashboard = 'calendar';
  String _calendarRecordsFilter = 'all';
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
        !(_syncCenter?.busy ?? false) &&
        !(_revisionCenter?.busy ?? false) &&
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
    // Retry deferred imports when the workspace becomes safe, not when
    // a specific destination happens to be selected.
    _retryWorkspaceSync();
  }

  /// Swipes follow the user's pinned module order, then remaining modules.
  /// Descendant horizontal scrolling controls keep their own gesture arena.
  void _openOverviewMetric(String destination) {
    switch (destination) {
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

  Future<void> _editProfile() async {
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
                          prefixIcon: const Icon(Icons.flag_outlined),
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
            key: selectedIndex == 5 || selectedIndex == 6
                ? ValueKey('module-stable-$selectedIndex')
                : ValueKey(
                    'module-$selectedIndex-sync-${_syncCenter?.revision ?? 0}'
                    '${_webReceive == null ? "" : "-web-${_webReceive!.revision}"}'
                    '${_revisionCenter == null ? "" : "-revision-${_revisionCenter!.revision}"}',
                  ),
            child: GestureDetector(
              key: const ValueKey('v075-module-swipe'),
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (_) => _horizontalSwipeDistance = 0,
              onHorizontalDragUpdate: (details) =>
                  _horizontalSwipeDistance += details.primaryDelta ?? 0,
              onHorizontalDragEnd: (details) {
                final direction = JStudiosV075SwipePolicy.direction(
                  distance: _horizontalSwipeDistance,
                  velocity: details.primaryVelocity ?? 0,
                );
                if (direction != null) {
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
          !(_syncCenter?.busy ?? false) &&
          !(_syncCenter?.conflictDialogOpen ?? false) &&
          !(_revisionCenter?.busy ?? false) &&
          !(signatureSync?.busy ?? false) &&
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
        child: JStudiosV074Excuses(
          key: ValueKey(
            'excuses-${widget.user!.id}-${_excuseFromAbsence?.day.microsecondsSinceEpoch ?? 0}-${_excuseFromAbsence?.fromMinute ?? 0}',
          ),
          user: widget.user!,
          settings: widget.settings,
          prefill: _excuseFromAbsence,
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
      return JStudiosV048FlexSettings(
        settings: widget.settings,
        texts: widget.texts,
        content: SettingsPanel(
          settings: widget.settings,
          texts: widget.texts,
          user: widget.user,
          profile: widget.profile,
          onEditProfile: _editProfile,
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
        ),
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
            const SizedBox(height: 8),
            Text(t('comingSoonHint'), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class SettingsPanel extends StatelessWidget {
  const SettingsPanel({
    super.key,
    required this.settings,
    required this.texts,
    this.user,
    this.profile,
    this.onEditProfile,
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
  final VoidCallback? onEditProfile;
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
      'oled': 'Pure OLED verwendet echtes Schwarz (#000000).',
    },
    'en': {
      'system': 'Automatically follows your system appearance.',
      'light': 'A bright interface for a clean look in daylight.',
      'dark': 'A dark interface with subtle gray surfaces.',
      'oled': 'Pure OLED uses true black (#000000).',
    },
    'lb': {
      'system': 'Den Design passt sech automatesch un d’Systemastellungen un.',
      'light':
          'Eng hell Uewerfläch fir eng kloer Duerstellung bei Dagesliicht.',
      'dark': 'Eng däischter Uewerfläch mat dezente groe Téin.',
      'oled': 'Pure OLED benotzt richteg Schwaarz (#000000).',
    },
    'ru': {
      'system': 'Оформление автоматически следует настройкам системы.',
      'light': 'Светлый интерфейс для комфортной работы днём.',
      'dark': 'Тёмный интерфейс с мягкими серыми оттенками.',
      'oled': 'Pure OLED использует настоящий чёрный цвет (#000000).',
    },
    'pl': {
      'system': 'Wygląd automatycznie dostosowuje się do ustawień systemu.',
      'light':
          'Jasny interfejs zapewniający czytelny wygląd w świetle dziennym.',
      'dark': 'Ciemny interfejs z delikatnymi odcieniami szarości.',
      'oled': 'Pure OLED korzysta z prawdziwej czerni (#000000).',
    },
    'tr': {
      'system': 'Görünüm otomatik olarak sistem ayarlarını izler.',
      'light': 'Gündüz kullanımına uygun aydınlık arayüz.',
      'dark': 'Yumuşak gri tonlarıyla koyu arayüz.',
      'oled': 'Pure OLED gerçek siyah (#000000) kullanır.',
    },
    'uk': {
      'system': 'Оформлення автоматично відповідає налаштуванням системи.',
      'light': 'Світлий інтерфейс для комфортної роботи вдень.',
      'dark': 'Темний інтерфейс із м’якими сірими відтінками.',
      'oled': 'Pure OLED використовує справжній чорний колір (#000000).',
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
  Widget _section(BuildContext context, String title, List<Widget> children) {
    final colors = Theme.of(context).colorScheme;
    final surface = isOled ? Colors.black : colors.surfaceContainerLow;
    final outline = isOled
        ? const Color(0xFF30313A)
        : colors.outlineVariant.withValues(alpha: 0.28);

    IconData symbol = Icons.tune_rounded;
    if (title == texts('profile')) {
      symbol = Icons.person_outline_rounded;
    } else if (title == texts('appearance')) {
      symbol = Icons.palette_outlined;
    } else if (title == texts('dashboard')) {
      symbol = Icons.dashboard_customize_outlined;
    } else if (title == texts('school')) {
      symbol = Icons.school_outlined;
    } else if (title ==
        ExcuseStrings(settings.effectiveLanguage)(
          ExcuseMessage.settingsTitle,
        )) {
      symbol = Icons.draw_outlined;
    } else if (title == texts('oneDrive')) {
      symbol = Icons.cloud_outlined;
    } else if (title == texts('privacy')) {
      symbol = Icons.shield_outlined;
    } else if (title == texts('about')) {
      symbol = Icons.info_outline_rounded;
    }

    // ListTile / InkWell must have a Material *inside* the colored surface.
    // A decorated Container between them and Material would hide ink effects
    // and trigger an assertion in Flutter widget tests.
    return Material(
      color: surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(30),
        side: BorderSide(color: outline, width: isOled ? 1 : 0.8),
      ),
      child: Padding(
        padding: EdgeInsets.all(settings.compactMode ? 17 : 23),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(symbol, color: colors.primary, size: 22),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Divider(height: 1, color: outline),
            const SizedBox(height: 17),
            ...children,
          ],
        ),
      ),
    );
  }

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

  @override
  Widget build(BuildContext context) {
    // Keep all pre-existing controls, persistence and translated labels.
    final hasUpdates = OtaUpdatePanel.isAvailable(context);
    final parts = <Widget>[
      if (hasUpdates) ...[
        OtaUpdatePanel(language: settings.effectiveLanguage),
        const SizedBox(height: 16),
      ],
      _section(context, texts('profile'), [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_circle_outlined),
          title: Text(profile?.displayName ?? texts('localProfile')),
          subtitle: Text(user?.email ?? texts('profileHint')),
          trailing: user != null
              ? IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: ShellStrings(settings.effectiveLanguage)(
                    ShellMessage.editProfile,
                  ),
                  onPressed: onEditProfile,
                )
              : null,
        ),
        if (profile != null) ...[
          const Divider(color: OledDesign.divider),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.flag_outlined),
            title: Text(
              jstudiosCountryName(
                profile!.country,
                language: settings.effectiveLanguage,
              ),
            ),
            subtitle: Text(
              profile!.biography.isEmpty
                  ? ShellStrings(settings.effectiveLanguage)(ShellMessage.noBio)
                  : profile!.biography,
            ),
          ),
        ],
      ]),

      const SizedBox(height: 16),

      _section(context, texts('appearance'), [
        Text(texts('language'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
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
            DropdownMenuItem(value: 'system', child: Text(texts('automatic'))),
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
        Text(texts('theme'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in AppThemeMode.values)
              ChoiceChip(
                label: Text(_themeLabel(mode)),
                selected: settings.themeMode == mode,
                side: isOled
                    ? BorderSide(
                        color: settings.themeMode == mode
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outline,
                        width: 1,
                      )
                    : null,
                onSelected: (_) => settings.setTheme(mode),
              ),
          ],
        ),
        const SizedBox(height: 10),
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

        if (!isOled) ...[
          const SizedBox(height: 26),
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
        const SizedBox(height: 26),
        if (isOled) ...[
          JStudiosV073ColorSettings(settings: settings),
          const SizedBox(height: 18),
        ],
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
          labels: [
            texts('dashboard'),
            texts('grades'),
            JStudiosV070Strings.text(settings.effectiveLanguage, 'timetable'),
            texts('report'),
            texts('subjects'),
            texts('settings'),
            ExcuseStrings(settings.effectiveLanguage)(
              ExcuseMessage.settingsTitle,
            ),
            AssessmentUiStrings(settings.effectiveLanguage)(
              AssessmentUiMessage.heading,
            ),
          ],
        ),
        const SizedBox(height: 24),
        JStudiosV065GlassPresets(settings: settings),
        JStudiosV044GlassControls(settings: settings),
        const SizedBox(height: 26),
        Text(texts('uiScale'), style: Theme.of(context).textTheme.titleMedium),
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
          texts('compactHint'),
          settings.compactMode,
          settings.setCompactMode,
        ),
        _toggle(
          texts('reducedMotion'),
          texts('reducedMotionHint'),
          settings.reduceMotion,
          settings.setReduceMotion,
        ),
      ]),

      const SizedBox(height: 16),

      _section(context, texts('dashboard'), [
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
        _toggle(
          texts('hideGrades'),
          texts('privacyHint'),
          settings.hideGradePreviews,
          settings.setHideGrades,
        ),
      ]),

      const SizedBox(height: 16),

      _section(context, texts('school'), [
        Text(texts('semester')),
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
        const SizedBox(height: 12),
        Text(texts('schoolHint')),
      ]),

      const SizedBox(height: 16),

      _section(
        context,
        ExcuseStrings(settings.effectiveLanguage)(ExcuseMessage.settingsTitle),
        [
          Text(
            ExcuseStrings(settings.effectiveLanguage)(
              ExcuseMessage.settingsHint,
            ),
          ),
          const SizedBox(height: 12),
          if (user != null)
            JStudiosSignatureSettings(
              key: ValueKey('signature-settings-${user!.tenantId}-${user!.id}'),
              user: user!,
              language: settings.effectiveLanguage,
            )
          else
            Text(
              ExcuseStrings(settings.effectiveLanguage)(ExcuseMessage.signIn),
            ),
        ],
      ),

      const SizedBox(height: 16),

      if (user != null) ...[
        _section(
          context,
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
          [
            SchoolSharePanel(
              key: ValueKey('school-share-${user!.tenantId}-${user!.id}'),
              user: user!,
              language: settings.effectiveLanguage,
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      _section(context, texts('oneDrive'), [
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
              title: Text(
                JStudiosAppVersion.nativePilotInspection
                    ? (ShellStrings(settings.effectiveLanguage)(
                        ShellMessage.pilotDisabled,
                      ))
                    : (ShellStrings(settings.effectiveLanguage)(
                        ShellMessage.revisionBlocked,
                      )),
              ),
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
      ]),

      const SizedBox(height: 16),

      _section(context, texts('privacy'), [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.shield_outlined),
          title: Text(texts('privateProfiles')),
          subtitle: Text(
            JStudiosAppVersion.signatureV3Enabled
                ? texts(
                    kIsWeb &&
                            JStudiosAppVersion.privateWebPreview &&
                            !JStudiosAppVersion.stableWebRelease
                        ? 'privateWebHintV3'
                        : 'privateHintV3',
                  )
                : kIsWeb && JStudiosAppVersion.privateWebPreview
                ? (ShellStrings(settings.effectiveLanguage)(
                    ShellMessage.webPrivacy,
                  ))
                : texts('privateHint'),
          ),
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
        if ((!kIsWeb || JStudiosAppVersion.privateWebPreview) && user != null)
          PrivateWebBackupPanel(
            key: ValueKey('private-web-backup-${user!.tenantId}-${user!.id}'),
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
                PrivateWebStoragePanel(language: settings.effectiveLanguage),
              ],
            )
          else
            PrivateWebStoragePanel(language: settings.effectiveLanguage),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _confirmReset(context),
          icon: const Icon(Icons.restart_alt),
          label: Text(texts('resetSettings')),
        ),
      ]),

      const SizedBox(height: 16),

      _section(context, texts('about'), [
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
        JStudiosV046FoldStatus(language: settings.effectiveLanguage),
        const Divider(height: 28),
        Center(
          child: Column(
            children: [
              const SizedBox(height: 12),
              const Icon(Icons.school_outlined, size: 48),
              const SizedBox(height: 12),
              Text(
                SkolaryBrand.fullName,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              if (SkolaryBrand.betaBuild) const Text(SkolaryBrand.displayName),
              const Text(JStudiosAppVersion.release),
              const SizedBox(height: 24),
              SkolaryAcknowledgementsButton(
                language: settings.effectiveLanguage,
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ]),
    ];

    return JStudiosV042SettingsLayout(
      sections: <Widget>[for (var i = 0; i < parts.length; i += 2) parts[i]],
      labels: <String>[
        if (hasUpdates) 'Updates',
        texts('profile'),
        texts('appearance'),
        texts('dashboard'),
        texts('school'),
        ExcuseStrings(settings.effectiveLanguage)(ExcuseMessage.settingsTitle),
        texts('oneDrive'),
        texts('privacy'),
        texts('about'),
      ],
      icons: <IconData>[
        if (hasUpdates) Icons.system_update_alt,
        Icons.person_outline_rounded,
        Icons.palette_outlined,
        Icons.dashboard_customize_outlined,
        Icons.school_outlined,
        Icons.draw_outlined,
        Icons.cloud_outlined,
        Icons.shield_outlined,
        Icons.info_outline_rounded,
      ],
      oled: isOled,
    );
  }
}
