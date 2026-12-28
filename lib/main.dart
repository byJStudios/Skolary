import 'app/navigation/windows_caption.dart';
import 'core/app_brand.dart';
import 'shared/widgets/skolary_wordmark.dart';
import 'shared/widgets/web_source_offer.dart';

import 'core/app_version.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:sqflite/sqflite.dart' as sqlite;

import 'core/access_control.dart';
import 'core/platform/private_browser_exit.dart';
import 'diagnostics/diagnostics_app_unsupported.dart'
    if (dart.library.io) 'diagnostics/diagnostics_app.dart';
import 'core/admin_panel.dart';

import 'dart:async';

import 'core/product_analytics.dart';
import 'core/product_analytics_choice.dart';
import 'core/product_analytics_archive.dart';
import 'core/product_device.dart';
import 'core/app_settings.dart';
import 'core/storage/oobe_local_evidence.dart';
import 'features/onboarding/oobe_guide.dart';
import 'features/onboarding/initial_language_screen.dart';
import 'features/onboarding/first_run_frame.dart';
import 'features/onboarding/setup_visibility.dart';
import 'core/oobe_strings.dart';
import 'core/oobe_preferences.dart';
import 'shared/l10n/profile_ui_strings.dart';
import 'core/shell_strings.dart';
import 'core/app_strings.dart';
import 'core/login_strings.dart';
import 'core/legal_release_bundle.dart';
import 'core/legal_acceptance.dart';
import 'core/legal_workspace_gate.dart';
import 'core/legal_strings.dart';
import 'data/storage/legal_account_store.dart';
import 'features/onboarding/legal_acceptance_dialog.dart';
import 'features/onboarding/legal_exit_export_dialog.dart';
import 'data/backup/legal_exit_export.dart';
import 'data/backup/legal_exit_location.dart';
import 'core/microsoft_auth.dart';
import 'core/profile_photo.dart';
import 'core/user_profile.dart';
import 'core/updates/profile_update_activity.dart';
import 'data/school_repository.dart';
import 'data/sync/private_web_sync_inspector.dart';
import 'data/sync/profile_sync_session.dart';
import 'domain/sync/profile_document.dart';
import 'data/sync/private_web_sync_baseline.dart';
import 'data/sync/private_web_receive_service.dart';
import 'data/sync/revision_owned_session.dart';
import 'data/sync/revision_probe_transport.dart';
import 'data/sync/revision_startup_policy.dart';
import 'data/storage/sqlite_sync_storage.dart';
import 'domain/sync/snapshot_protocol.dart';
import 'features/profile/analytics_choice_dialog.dart';
import 'features/profile/profile_editor.dart';
import 'features/profile/profile_conflict_dialog.dart';
import 'features/settings/revision_sync_panel.dart';
import 'features/excuses/signature_portal.dart';
import 'features/excuses/signature_sync_controller.dart';
import 'features/excuses/signature_v3_controller.dart';

import 'app/app_shell.dart' as previous;
import 'features/profile/profile_menu.dart';

// Skolary by JStudios
// Version 0.3.5 - Local Profile Pictures

export 'app/app_shell.dart' show SchulManagerApp, ManagerHome, SettingsPanel;

const bool jstudiosDiagnostics = bool.fromEnvironment(
  'JSTUDIOS_DIAGNOSTICS',
  defaultValue: false,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (jstudiosDiagnostics) {
    runApp(const JStudiosDiagnosticsApp());
  } else {
    await WindowsCaptionFrame.prepare();
    runApp(const JStudiosAccessGate());
  }
}

class JStudiosAccessGate extends StatefulWidget {
  const JStudiosAccessGate({
    super.key,
    this.preparePrivateWebWorkspace,
    this.restartPrivateWebDocument,
    this.reportPrivateWebUpdateSafe,
    this.reportPrivateWebSetupVisible,
    this.reportPrivateWebLanguage,
    this.confirmPrivateWebNoSchoolFiles,
    this.openPrivateWebReadOnlySchool,
  });

  /// Only the isolated private web entry point supplies this callback.
  /// It is invoked after the unchanged account/license access decision.
  final Future<void> Function(MicrosoftUser)? preparePrivateWebWorkspace;

  /// A private browser workspace cannot be reused for a different identity.
  final VoidCallback? restartPrivateWebDocument;
  final ValueChanged<bool>? reportPrivateWebUpdateSafe;
  final ValueChanged<bool>? reportPrivateWebSetupVisible;
  final ValueChanged<String>? reportPrivateWebLanguage;

  /// The isolated PWA entrypoint supplies lease-checked metadata and a
  /// read-only adapter. Neither registers or opens the normal workspace.
  final Future<bool> Function(String scope)? confirmPrivateWebNoSchoolFiles;
  final Future<sqlite.Database?> Function(String scope)?
  openPrivateWebReadOnlySchool;

  @override
  State<JStudiosAccessGate> createState() => _JStudiosAccessGateState();
}

class _JStudiosAccessGateState extends State<JStudiosAccessGate>
    with WidgetsBindingObserver {
  final _brandSession = SkolaryWordmarkSession();
  final MicrosoftAuthService _auth = MicrosoftAuthService();
  final UserProfileRepository _profiles = UserProfileRepository();
  final ProfilePhotoRepository _photos = ProfilePhotoRepository();
  final AccessControl _access = AccessControl();

  final TextEditingController _licenseController = TextEditingController();
  final _loginNavigator = GlobalKey<NavigatorState>();
  LegalDocumentBundle? _verifiedLegalBundle;
  late final _legalGate = LegalWorkspaceGate(
    loadBundle: _loadLegalBundle,
    openStore: openLegalAccountStore,
    closeStore: closeLegalAccountStore,
    now: DateTime.now,
  );
  LegalEntryOutcome? _legalFailure;
  bool _legalEntryRunning = false;

  MicrosoftUser? _user;
  MicrosoftUser? _pendingUser;
  bool? _pendingReceivePreference;

  LocalUserProfile? _profile;
  AppSettingsController? _settings;

  Uint8List? _avatar;
  ProfileSyncSession? _profileSync;
  ProductAnalyticsSession? _productAnalytics;
  ProductAnalyticsChoiceController? _analyticsChoice;
  OwnerAnalyticsArchiveSync? _ownerArchive;
  bool _sessionDetails = false;
  String? _analyticsSessionRevision;
  String? _analyticsCleanupKey;
  bool _profileSyncLoadFailed = false;

  bool _busy = false;
  bool _restoring = true;
  bool _adminPanelOpen = false;
  final _ownerNavigator = GlobalKey<NavigatorState>();

  @override
  Future<bool> didPopRoute() async {
    if (!_adminPanelOpen) return false;
    final navigator = _ownerNavigator.currentState;
    if (navigator != null) await navigator.maybePop();
    return true;
  }

  bool _webExitInProgress = false;
  bool _signatureSigningOut = false;
  bool _revisionOnly = false;
  RevisionOwnedSession? _revisionOwner;

  LoginMessage? _error;
  LoginMessage? _restoreError;
  final _loginLanguageStore = LoginLanguagePreference();
  String _loginLanguage = 'system';
  int _languageSelection = 0;
  bool get _isolatedSignaturePortal =>
      kIsWeb &&
      JStudiosAppVersion.parallelSignaturePortalPreview &&
      SignaturePortal.requested(Uri.base);
  bool get _firstLanguageEnabled =>
      !_isolatedSignaturePortal &&
      const bool.fromEnvironment('SKOLARY_OOBE_ENABLED');
  bool _chooseInitialLanguage = false;
  bool _firstRunSession = false;
  bool _chooseInitialDesign = false;
  OobeChoice? _earlyChoice;
  bool _initialLanguageSaving = false;
  bool _initialLanguageFailed = false;
  bool _loginBootstrapped = false;
  int _setupRoutes = 0;
  bool? _reportedSetupVisibility;

  void _reportSetupVisibility() {
    final visible =
        (_firstLanguageEnabled && !_loginBootstrapped) ||
        _firstRunSession ||
        _setupRoutes > 0;
    if (_reportedSetupVisibility == visible) return;
    _reportedSetupVisibility = visible;
    widget.reportPrivateWebSetupVisible?.call(visible);
  }

  void _setupRouteChanged(bool visible) {
    if (!mounted) return;
    if (visible) {
      _setupRoutes++;
    } else if (_setupRoutes > 0) {
      _setupRoutes--;
    }
    _reportSetupVisibility();
  }

  Future<void> _bootstrapLogin() async {
    String? stored;
    var pendingAppearance = false;
    try {
      stored = await _loginLanguageStore.loadStored();
      pendingAppearance = await _loginLanguageStore.hasPendingAppearance();
    } catch (_) {
      // Unknown preferences must not be interpreted as a saved choice.
    }
    if (!mounted) return;
    _loginBootstrapped = true;
    if (_firstLanguageEnabled && (stored == null || pendingAppearance)) {
      setState(() {
        _loginLanguage = LoginLanguagePreference.resolve(
          stored ?? 'system',
          WidgetsBinding.instance.platformDispatcher.locale.languageCode,
        );
        _chooseInitialLanguage = stored == null;
        _chooseInitialDesign = stored != null;
        _firstRunSession = true;
        _restoring = false;
      });
      _sessionFrame("onboarding.ready");
      return;
    }
    setState(() => _loginLanguage = stored ?? 'system');
    await _restoreSession();
  }

  void _confirmInitialLanguage() {
    if (!_chooseInitialLanguage || _initialLanguageSaving) return;
    setState(() {
      _chooseInitialLanguage = false;
      _chooseInitialDesign = true;
      _initialLanguageFailed = false;
    });
  }

  Future<void> _confirmInitialDesign(OobeChoice choice) async {
    if (!_chooseInitialDesign || _initialLanguageSaving) return;
    final selected = _loginLanguage;
    setState(() {
      _initialLanguageSaving = true;
      _initialLanguageFailed = false;
    });
    try {
      await _loginLanguageStore.confirmInitialWithPendingAppearance(selected);
      if (!mounted) return;
      setState(() {
        _earlyChoice = choice;
        _chooseInitialDesign = false;
        _initialLanguageSaving = false;
        _restoring = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _initialLanguageSaving = false;
          _initialLanguageFailed = true;
          _chooseInitialDesign = false;
          _chooseInitialLanguage = true;
        });
      }
      return;
    }
    await _restoreSession();
  }

  Future<void> _selectLoginLanguage(String? value) async {
    if (value == null || !LoginLanguagePreference.supported(value)) return;
    final generation = ++_languageSelection;
    setState(() => _loginLanguage = value);
    try {
      await _loginLanguageStore.save(value);
    } catch (_) {
      if (mounted && generation == _languageSelection) {
        setState(() => _error = LoginMessage.preferenceFailed);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (WindowsCaptionFrame.supported) {
      // Session restoration has no geometry dependency. Begin after initState
      // even if the native surface has not yet produced a frame.
      scheduleMicrotask(() {
        if (mounted) unawaited(_bootstrapLogin());
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _bootstrapLogin();
        }
      });
    }
  }

  Future<LegalDocumentBundle> _loadLegalBundle() async {
    final cached = _verifiedLegalBundle;
    if (cached != null) return cached;
    final bundle = await LegalReleaseBundle.load();
    if (mounted) _verifiedLegalBundle = bundle;
    return bundle;
  }

  /// With the legal release gate enabled, do not begin authentication
  /// without a verified, locally readable notice.
  Future<bool> _legalDocumentsReady() async {
    if (!LegalReleaseBundle.enabled) return true;
    try {
      await _loadLegalBundle();
      return mounted && !_webExitInProgress;
    } catch (_) {
      if (mounted) {
        setState(() {
          _restoring = false;
          _busy = false;
          _legalFailure = LegalEntryOutcome.unavailable;
          _pendingReceivePreference = null;
        });
      }
      return false;
    }
  }

  Future<void> _readPreAuthDocument(
    LegalDocumentKind kind,
    String language,
  ) async {
    if (!LegalReleaseBundle.enabled) {
      final path = kind == LegalDocumentKind.terms
          ? 'nutzungsbedingungen'
          : 'datenschutz';
      await launchUrl(
        Uri.parse('https://jstudios.pages.dev/skolary/$path/'),
        mode: LaunchMode.externalApplication,
      );
      return;
    }
    try {
      final bundle = await _loadLegalBundle();
      final navigator = _loginNavigator.currentState;
      if (!mounted || navigator == null || !navigator.mounted) return;
      await LegalDocumentReader.open(
        navigator.context,
        document: kind == LegalDocumentKind.terms
            ? bundle.terms
            : bundle.privacy,
        language: language,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _legalFailure = LegalEntryOutcome.unavailable);
      }
    }
  }

  Future<bool> _authorizeUser(MicrosoftUser user) async {
    if (AccessControl.isAdmin(user)) return true;
    if (!AccessControl.accountAdmissionEnabled) {
      return _access.hasValidSavedLicense(user);
    }
    try {
      return await _access.renewOrClaimAccount(
        user,
        () => _auth.admissionAccessTokenFor(user),
      );
    } catch (_) {
      if (mounted) setState(() => _error = LoginMessage.admissionUnavailable);
      return false;
    }
  }

  void _sessionFrame(String phase) {
    if (!mounted || !WindowsCaptionFrame.supported) return;
    if (const bool.fromEnvironment('SKOLARY_START_TRACE')) {
      debugPrint(
        'SKOLARY_START $phase state=${WidgetsBinding.instance.lifecycleState?.name} restoring=$_restoring busy=$_busy',
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) debugPrint('SKOLARY_PAINT $phase');
      });
    }
    unawaited(WindowsCaptionFrame.refreshSessionFrame());
  }

  Future<void> _restoreSession() async {
    if (_busy || _chooseInitialLanguage || _chooseInitialDesign) return;
    _pendingReceivePreference = null;

    setState(() {
      _restoring = true;
      _legalFailure = null;
      _restoreError = null;
      _error = null;
    });

    try {
      if (!await _legalDocumentsReady()) return;
      _sessionFrame('restore.begin');
      final user = await _auth.restoreSession();
      _sessionFrame(
        user == null ? 'restore.interactiveRequired' : 'restore.identity',
      );

      if (!mounted) return;

      if (user == null) {
        setState(() {
          _restoring = false;
        });
        return;
      }

      // Ein gueltiger Microsoft-Token allein
      // ersetzt nicht die JStudios-Zugangsfreigabe.
      final allowed = await _authorizeUser(user);

      if (!mounted) return;

      if (!allowed) {
        setState(() {
          _pendingUser = user;
          _restoring = false;
        });
        return;
      }

      await _enterApplication(user);
    } catch (error) {
      if (kIsWeb && _auth.browserSessionVerified) {
        try {
          await _auth.signOut();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _restoring = false;
        _restoreError = LoginMessage.restoreFailed;
      });
    } finally {
      _sessionFrame("restore.settled");
    }
  }

  Future<void> _signIn({bool connectOneDrive = false}) async {
    if (_busy || _restoring || _chooseInitialLanguage || _chooseInitialDesign) {
      return;
    }
    widget.reportPrivateWebUpdateSafe?.call(false);
    _pendingReceivePreference = kIsWeb && JStudiosAppVersion.pilotWeb
        ? connectOneDrive
        : null;

    setState(() {
      _busy = true;
      _legalFailure = null;
      _error = null;
      _restoreError = null;
    });

    _sessionFrame("interactive.begin");
    try {
      // The verified bundle was loaded before the login screen became ready.
      // Avoid an asynchronous boundary before browser popup authentication.
      if (LegalReleaseBundle.enabled && _verifiedLegalBundle == null) {
        if (!await _legalDocumentsReady()) return;
      }
      if (!mounted || _webExitInProgress) return;
      final user = await _auth.signIn(connectOneDrive: connectOneDrive);

      final allowed = await _authorizeUser(user);

      if (!mounted) return;

      if (!allowed) {
        setState(() {
          _pendingUser = user;
          _busy = false;
        });
        return;
      }

      await _enterApplication(user);
    } catch (error) {
      if (kIsWeb) {
        try {
          await _auth.signOut();
        } catch (_) {
          // The workspace stays closed if cache cleanup cannot be verified.
        }
      }
      if (!mounted) return;

      setState(() {
        _busy = false;
        _error = LoginMessage.loginFailed;
      });
    } finally {
      _sessionFrame("interactive.settled");
    }
  }

  Future<bool> _authorizeLegalEntry(MicrosoftUser user) async {
    if (!mounted || _webExitInProgress || _user != null || _legalEntryRunning) {
      return false;
    }
    _legalEntryRunning = true;
    setState(() {
      _busy = true;
      _legalFailure = null;
    });
    try {
      final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
          .firstMatch(
            JStudiosSchoolRepository.scopedFileName(user.tenantId, user.id),
          )
          ?.group(1);
      bool active() =>
          mounted &&
          !_webExitInProgress &&
          _user == null &&
          _legalEntryRunning &&
          (!kIsWeb || _auth.browserIdentityMatches(user));
      final language = LoginLanguagePreference.resolve(
        _loginLanguage,
        WidgetsBinding.instance.platformDispatcher.locale.languageCode,
      );
      bool? analyticsIntent;
      ProductAnalyticsChoice? analyticsInitial;
      final result = scope == null
          ? LegalEntryOutcome.unavailable
          : await _legalGate.authorize(
              scope: scope,
              language: language,
              sessionActive: active,
              prompt: (bundle, language) async {
                final navigator = _loginNavigator.currentState;
                if (!active() || navigator == null || !navigator.mounted) {
                  throw StateError('Legal prompt unavailable.');
                }
                // The verified account may read its cosmetic preferences
                // before re-consent. Full settings load, school storage and
                // synchronization remain behind the legal gate.
                final appearance = AppSettingsController(
                  storageScope: RevisionAccountSyncPreview.preflightOnly
                      ? 'revision-preflight-${user.tenantId}-${user.id}'
                      : 'entra-${user.tenantId}-${user.id}',
                );
                ThemeData? savedTheme;
                try {
                  if (await appearance.readLegalAppearance()) {
                    final mode = appearance.themeMode;
                    final brightness = switch (mode) {
                      AppThemeMode.light => Brightness.light,
                      AppThemeMode.dark || AppThemeMode.oled => Brightness.dark,
                      AppThemeMode.system =>
                        WidgetsBinding
                            .instance
                            .platformDispatcher
                            .platformBrightness,
                    };
                    savedTheme = previous.SchulManagerApp.buildThemeForSettings(
                      appearance,
                      brightness,
                      oled: mode == AppThemeMode.oled,
                    );
                  }
                } catch (_) {
                  // Invalid or unavailable cosmetic data cannot bypass
                  // the legal gate or prevent the default legal prompt.
                } finally {
                  appearance.dispose();
                }
                if (!active() || !navigator.mounted) {
                  throw StateError('Legal prompt unavailable.');
                }
                if (_analyticsEligible) {
                  final transport = ProductAnalyticsChoiceTransport(
                    endpoint: Uri.parse(AccessControl.centralAuthorityEndpoint)
                        .replace(path: '/v1/analytics/preference'),
                    token: () => _auth.admissionAccessTokenFor(user),
                    active: active,
                  );
                  try {
                    analyticsInitial = await transport
                        .request({'v': 2, 'action': 'get'})
                        .timeout(const Duration(seconds: 5));
                  } catch (_) {}
                }
                if (!active() || !navigator.mounted) {
                  throw StateError('Legal prompt unavailable.');
                }
                final intent = await LegalAcceptanceDialog.open(
                  navigator.context,
                  analyticsChoiceAvailable: _analyticsEligible,
                  analyticsInitial: analyticsInitial?.setupValue,
                  bundle: bundle,
                  language: language,
                  fullscreen: _firstLanguageEnabled && savedTheme == null,
                  appearanceTheme: savedTheme,
                  palette: savedTheme != null || _earlyChoice == null
                      ? null
                      : firstRunPalette(_earlyChoice?.preset),
                  step: _earlyChoice == null ? 3 : 4,
                );
                // Legal acknowledgement alone is not analytics consent.
                analyticsIntent =
                    intent?.analyticsChoice == analyticsInitial?.setupValue
                    ? null
                    : intent?.analyticsChoice;
                return intent;
              },
            );
      if (result == LegalEntryOutcome.accepted && active()) {
        var choice = analyticsIntent;
        if (_analyticsEligible &&
            (choice != null || analyticsInitial?.revision == null)) {
          final transport = ProductAnalyticsChoiceTransport(
            endpoint: Uri.parse(AccessControl.centralAuthorityEndpoint)
                .replace(path: '/v1/analytics/preference'),
            token: () => _auth.admissionAccessTokenFor(user),
            active: active,
          );
          final controller = ProductAnalyticsChoiceController(
            accountScope: ProfileDocument.accountFor(user),
            request: transport.request,
            active: active,
            foreground: () => true,
            noticeVersion: 1,
          );
          try {
            await controller
                .refresh(initialize: choice == null)
                .timeout(const Duration(seconds: 5));
            // A later admission without a prior grant needs its own decision.
            // A timeout or a recorded withdrawal never becomes a grant.
            if (choice == null &&
                active() &&
                controller.choice?.uninitialized == true) {
              final nav = _loginNavigator.currentState;
              if (nav != null && nav.mounted) {
                analyticsInitial = controller.choice;
                choice = await AnalyticsDisclosure.select(
                  nav.context,
                  language,
                  current: true,
                );
              }
            }
            if (choice != null &&
                active() &&
                (!choice ||
                    (analyticsInitial != null &&
                        controller.choice?.revision ==
                            analyticsInitial!.revision))) {
              await controller.change(choice, toggle: !choice);
            }
          } catch (_) {
            // Optional analytics does not gate admission.
          } finally {
            controller.dispose();
          }
        }
        return active();
      }
      // Explicit decline may be followed by a local-only export before
      // sign-out. Never register or initialize the writable school workspace.
      final openReadOnly = kIsWeb
          ? widget.openPrivateWebReadOnlySchool
          : openExistingLegalExitDatabase;
      if (result == LegalEntryOutcome.declined &&
          openReadOnly != null &&
          !JStudiosAppVersion.nativePilotInspection &&
          !RevisionAccountSyncPreview.preflightOnly &&
          active()) {
        final nav = _loginNavigator.currentState;
        if (nav != null && nav.mounted) {
          final export = LegalExitExport(
            scope: JStudiosSchoolRepository.scopedFileName(
              user.tenantId,
              user.id,
            ),
            openExistingReadOnly: openReadOnly,
            sessionActive: active,
            now: DateTime.now,
          );
          try {
            await LegalExitExportDialog.open(
              nav.context,
              language: language,
              sessionActive: active,
              create: export.export,
            );
          } catch (_) {
            // Always continue to sign-out, never open ordinary workspace.
          }
        }
      }
      // Never reuse a browser document after a refused/failed account entry,
      // including its isolated recovery worker and cached OAuth identity.
      if (kIsWeb) {
        await _exitPrivateWebWorkspace();
        return false;
      }
      // Refusal/failure never opens a workspace or deletes local school data.
      // End the attempted authentication so a later retry is intentional.
      var failure = result == LegalEntryOutcome.declined
          ? result
          : LegalEntryOutcome.unavailable;
      try {
        await _auth.signOut();
      } catch (_) {
        failure = LegalEntryOutcome.unavailable;
      }
      if (mounted) {
        setState(() {
          _pendingUser = null;
          _pendingReceivePreference = null;
          _busy = false;
          _restoring = false;
          _error = null;
          _restoreError = null;
          _legalFailure = failure;
        });
        _licenseController.clear();
      }
      return false;
    } finally {
      _legalEntryRunning = false;
    }
  }

  Future<void> _offerInitialOobe(
    MicrosoftUser user,
    AppSettingsController settings,
  ) async {
    if (!const bool.fromEnvironment('SKOLARY_OOBE_ENABLED') ||
        (kIsWeb && widget.confirmPrivateWebNoSchoolFiles == null) ||
        JStudiosAppVersion.nativePilotInspection ||
        RevisionAccountSyncPreview.preflightOnly) {
      return;
    }
    bool active() =>
        mounted &&
        !_webExitInProgress &&
        _user == null &&
        (!kIsWeb || _auth.browserIdentityMatches(user));
    final profilePrefix = 'jstudios.profile.${user.tenantId}.${user.id}.';
    final scope = JStudiosSchoolRepository.scopedFileName(
      user.tenantId,
      user.id,
    );
    Future<bool> noExistingFiles() async {
      if (!active()) return false;
      if (kIsWeb) {
        final probe = widget.confirmPrivateWebNoSchoolFiles;
        return probe != null && await probe(scope) && active();
      }
      return await hasNoExistingOobeFiles(
            schoolFileName: scope,
            profileFileName: _photos.fileName(user),
          ) &&
          active();
    }

    try {
      if (!active() ||
          !await settings.canOfferInitialOobe(
            profilePrefix: profilePrefix,
            noExistingFiles: noExistingFiles,
          ) ||
          !active()) {
        return;
      }
      final nav = _loginNavigator.currentState;
      if (nav == null || !nav.mounted) return;
      final language = LoginLanguagePreference.resolve(
        _loginLanguage,
        WidgetsBinding.instance.platformDispatcher.locale.languageCode,
      );
      final result = await OobeGuide.openSetup(
        nav.context,
        language: language,
        legalGate: LegalReleaseBundle.enabled,
        initialChoice: _earlyChoice,
        reduceMotion: WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations,
      );
      if (result == null || !active()) return;
      await settings.completeInitialOobe(
        result,
        profilePrefix: profilePrefix,
        noExistingFiles: noExistingFiles,
        sessionActive: active,
      );
    } catch (_) {
      // Optional onboarding cannot prevent the authorized local workspace.
    }
  }

  Future<void> _enterApplication(MicrosoftUser user) async {
    // All three authenticated/authorized entry paths converge here.
    // No school DB, workspace registration, full settings load or sync opens
    // before the legal gate. Only scoped cosmetic reads are allowed in its
    // prompt. Old pilot builds remain unchanged until explicitly enabled.
    if (LegalReleaseBundle.enabled && !await _authorizeLegalEntry(user)) return;
    if (!mounted || _webExitInProgress) return;
    var opening = true, revisionOnly = false;
    RevisionOwnedSession? revisionOwner;
    final settings = AppSettingsController(
      storageScope: RevisionAccountSyncPreview.preflightOnly
          ? 'revision-preflight-${user.tenantId}-${user.id}'
          : 'entra-${user.tenantId}-${user.id}',
    );

    try {
      if (!_isolatedSignaturePortal) await _offerInitialOobe(user, settings);
      if (!mounted || _webExitInProgress) {
        settings.dispose();
        return;
      }
      if (kIsWeb) {
        if (!_auth.browserIdentityMatches(user)) {
          throw StateError('Browser identity no longer verified.');
        }
        final prepare = widget.preparePrivateWebWorkspace;
        if (!const bool.fromEnvironment('SKOLARY_PRIVATE_WEB_PREVIEW') ||
            prepare == null) {
          throw StateError('Private Browser-Vorschau nicht konfiguriert.');
        }
        await prepare(user);
      }
      if (_isolatedSignaturePortal) {
        await settings.loadSignaturePortalLanguage(_loginLanguage);
        if (!mounted || _webExitInProgress) {
          settings.dispose();
          return;
        }
        if (!_auth.browserIdentityMatches(user)) {
          throw StateError('Browser identity no longer verified.');
        }
        // Legal and admission gates have completed. A signature-only
        // document must never inspect or register school SQLite storage.
        setState(() {
          _revisionOnly = false;
          _revisionOwner = null;
          _signatureSigningOut = false;
          _user = user;
          _firstRunSession = false;
          _earlyChoice = null;
          _pendingUser = null;
          _pendingReceivePreference = null;
          _profile = LocalUserProfile(displayName: user.displayName);
          _settings = settings;
          _avatar = null;
          _busy = false;
          _restoring = false;
          _error = null;
          _restoreError = null;
          _adminPanelOpen = false;
        });
        opening = false;
        return;
      }
      await settings.load();
      try {
        await settings.adoptInitialLanguage(_loginLanguage);
      } catch (_) {
        // A cosmetic preference must not prevent an authorized workspace.
      }
      final preference = _pendingReceivePreference;
      if (kIsWeb && preference != null) {
        await settings.setPrivateWebReceiveEnabled(preference);
        _pendingReceivePreference = null;
      }

      final profile = await _profiles.load(user);

      // Foto ist optional. Ein Fehler beim Bild darf
      // nicht die gesamte Anmeldung verhindern.
      Uint8List? photo;

      try {
        photo = await _photos.load(user);
      } catch (_) {
        photo = null;
      }

      if (!mounted) {
        settings.dispose();
        return;
      }

      // Select sync mode before the home shell exists. A revision-only
      // launch cannot instantiate the legacy coordinator, even on failure.
      if (_user != null) throw StateError('Workspace already active.');
      final accountScope = JStudiosSchoolRepository.scopedFileName(
        user.tenantId,
        user.id,
      );
      final stored = await SqliteSyncStorage.inspectAccountRevision(
        schoolFileName: accountScope,
      );
      final route = RevisionStartupPolicy.choose(
        previewRequested: RevisionStartupPolicy.requested,
        writePreviewEnabled: RevisionAccountSyncPreview.enabled,
        supportedPlatform: _revisionPlatformSupported,
        requireLocalIntent: RevisionStartupPolicy.optInRequired,
        accountScope: accountScope,
        authorizedScope: RevisionStartupPolicy.approvedScope,
        storage: stored,
        localInspectionOnly:
            !kIsWeb && JStudiosAppVersion.nativePilotInspection,
      );
      revisionOnly = route != RevisionStartupRoute.legacy;
      if (!mounted) {
        settings.dispose();
        return;
      }
      if (route == RevisionStartupRoute.revisionPreview) {
        bool active() =>
            mounted &&
            !_webExitInProgress &&
            (opening || identical(_user, user) && _revisionOnly);
        try {
          revisionOwner = await _auth.openRevisionWorkspace(
            user,
            workspaceActive: active,
            legacyQuiescent: () => active() && revisionOnly,
            cutoverAuthorized: () =>
                active() &&
                RevisionStartupPolicy.requested &&
                accountScope == RevisionStartupPolicy.approvedScope,
            pendingLegacyWrite: () async {
              if (!active()) return true;
              // Native legacy sync has no durable pending journal. Only join an
              // existing verified migration after the old coordinator is drained.
              if (!kIsWeb) return false;
              final legacy = await SqliteSyncStorage.openPrivate(accountScope);
              try {
                return !active() ||
                    await legacy.readPendingWrite(legacy.scope) != null;
              } finally {
                await legacy.close();
              }
            },
            allowInitialPublication: kIsWeb,
            writer: kIsWeb
                ? 'skolary-pwa-revision-preview'
                : 'skolary-native-revision-preview',
          );
        } catch (_) {
          // Local-only is deliberate. Do not restart the legacy sync path.
          revisionOwner = null;
        }
      }
      if (!mounted) {
        opening = false;
        await revisionOwner?.close();
        settings.dispose();
        return;
      }

      ProfileSyncSession? profileSync;
      var profileSyncLoadFailed = false;
      if (JStudiosAppVersion.profileSyncEnabled &&
          (!JStudiosAppVersion.profileOwnerOnly ||
              AccessControl.isAdmin(user)) &&
          (!JStudiosAppVersion.profileOwnerWebAppTest ||
              (kIsWeb &&
                  JStudiosAppVersion.permitsOwnerProfileWebApp(
                    Uri.base,
                    user.tenantId,
                    user.id,
                  ))) &&
          !JStudiosAppVersion.nativePilotInspection &&
          !revisionOnly) {
        try {
          bool active() =>
              mounted &&
              !_webExitInProgress &&
              (opening ||
                  (!_signatureSigningOut &&
                      identical(_user, user) &&
                      !_revisionOnly));
          profileSync = await ProfileSyncSession.open(
            user: user,
            legacyFactory: () => ProfileDocument(
              account: ProfileDocument.accountFor(user),
              profile: profile,
              photo: photo,
            ),
            workspaceActive: active,
            cloudAllowed: () =>
                active() &&
                JStudiosAppVersion.profileGraphCasVerified &&
                (!kIsWeb ||
                    (settings.privateWebReceiveEnabled ??
                        JStudiosAppVersion.privateWebSilentReceive)),
            openTransport: (admitted) =>
                _auth.openProfileCloud(user, active: admitted),
          );
        } catch (_) {
          // A malformed/corrupt journal is not overwritten or re-migrated.
          // Preserve login and legacy data; editing is blocked until recovery.
          profileSyncLoadFailed = true;
        }
      }
      if (!mounted || _webExitInProgress) {
        profileSync?.dispose();
        await revisionOwner?.close();
        settings.dispose();
        return;
      }

      final completedFirstRun = _firstRunSession;
      setState(() {
        _revisionOnly = revisionOnly;
        _revisionOwner = revisionOwner;
        _signatureSigningOut = false;
        _user = user;
        _firstRunSession = false;
        _earlyChoice = null;
        _pendingUser = null;
        _profileSync = profileSync;
        _profileSyncLoadFailed = profileSyncLoadFailed;
        _profile = profileSync?.state.draft.profile ?? profile;
        _settings = settings;
        _avatar = profileSync == null ? photo : profileSync.state.draft.photo;

        _busy = false;
        _restoring = false;
        _error = null;
        _restoreError = null;
        _adminPanelOpen = false;
      });
      _sessionFrame("workspace.ready");
      opening = false;
      _startProductAnalytics(user);
      _startOwnerArchive(user);
      final syncedProfile = profileSync;
      if (syncedProfile != null) {
        syncedProfile.addListener(() {
          if (mounted &&
              identical(_user, user) &&
              identical(_profileSync, syncedProfile)) {
            setState(() {
              _profile = syncedProfile.state.draft.profile;
              _avatar = syncedProfile.state.draft.photo;
            });
          }
        });
        syncedProfile.syncDashboard = (transport, admitted) async {
          if (transport is ProfileGraphTransport && admitted()) {
            await settings.synchronizeDashboard(
              transport.dashboard(),
              ProfileDocument.accountFor(user),
              admitted,
            );
          }
        };
        settings.dashboardChanged = syncedProfile.synchronize;
        syncedProfile.start();
      }
      if (completedFirstRun) {
        try {
          await _loginLanguageStore.clearPendingAppearance();
        } catch (_) {
          // A device-local cosmetic marker cannot revoke a valid workspace.
        }
      }
    } catch (_) {
      opening = false;
      await revisionOwner?.close();
      settings.dispose();
      rethrow;
    }
  }

  Future<void> _activateLicense() async {
    final user = _pendingUser;

    if (user == null || _busy) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final valid = AccessControl.accountAdmissionEnabled
          ? await _authorizeUser(user)
          : await _access.activate(user, _licenseController.text);

      if (!valid) {
        if (!mounted) return;

        setState(() {
          _busy = false;
          _error = AccessControl.accountAdmissionEnabled
              ? (_error ?? LoginMessage.admissionDenied)
              : LoginMessage.invalidInvite;
        });
        return;
      }

      _licenseController.clear();
      await _enterApplication(user);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _busy = false;
        _error = LoginMessage.activateFailed;
      });
    }
  }

  // Wird weiterhin vom bisherigen Skolary
  // fuer Anzeigename, Biografie und Flagge verwendet.
  Future<void> _saveProfile(LocalUserProfile newProfile) async {
    final user = _user;

    if (user == null) return;

    if (_profileSyncLoadFailed) throw StateError('Profile journal unavailable');
    final sync = _profileSync;
    if (sync != null) {
      final before = sync.state.draft;
      await sync.edit(
        before,
        ProfileDocument(
          account: before.account,
          profile: newProfile,
          photo: before.photo,
        ),
      );
      return;
    }
    await _profiles.save(user, newProfile);

    if (mounted && identical(_user, user)) {
      setState(() {
        _profile = newProfile;
      });
    }
  }

  Future<void> _saveEditedProfile(
    ProfileEditResult result, {
    ProfileDocument? editorBase,
  }) async {
    final user = _user;
    if (user == null) {
      return;
    }

    if (_profileSyncLoadFailed) throw StateError('Profile journal unavailable');
    final sync = _profileSync;
    if (sync != null) {
      final before = editorBase ?? sync.state.draft;
      await sync.edit(
        before,
        ProfileDocument(
          account: before.account,
          profile: result.profile,
          photo: result.photoChanged ? result.photo : before.photo,
        ),
      );
      return;
    }
    await ProfileUpdateActivity.run(user, () async {
      final photo = result.photo;
      if (result.photoChanged) {
        if (photo == null) {
          await _photos.remove(user);
        } else {
          await _photos.save(user, photo);
        }
      }
      await _profiles.save(user, result.profile);
      if (!mounted || !identical(_user, user)) return;
      setState(() {
        _profile = result.profile;
        if (result.photoChanged) {
          _avatar = photo;
        }
      });
    });
  }

  bool get _analyticsEligible =>
      ProductAnalyticsPolicy.canCollect() &&
      AccessControl.directoryAdmissionEnabled &&
      !(kIsWeb && RevisionAccountSyncPreview.preflightOnly) &&
      !_isolatedSignaturePortal &&
      !JStudiosAppVersion.nativePilotInspection &&
      !JStudiosAppVersion.profileOwnerWebAppTest;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    _sessionFrame("resumed");
    final archive = _ownerArchive;
    if (archive != null) unawaited(archive.sync());
    final controller = _analyticsChoice;
    if (controller == null) return;
    unawaited(() async {
      await controller.refresh();
      if (!mounted || !identical(_analyticsChoice, controller)) return;
      await _productAnalytics?.flush();
    }());
  }

  void _startOwnerArchive(MicrosoftUser user) {
    if (kIsWeb ||
        !ProductAnalyticsPolicy.archiveAuthority ||
        !ProductAnalyticsPolicy.ownerPanelEnabled ||
        !AccessControl.isAdmin(user) ||
        !JStudiosAppVersion.profileGraphCasVerified ||
        JStudiosAppVersion.nativePilotInspection) {
      return;
    }
    bool active() =>
        mounted &&
        identical(_user, user) &&
        !_webExitInProgress &&
        !_signatureSigningOut &&
        AccessControl.isAdmin(user) &&
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed);
    final archive = OwnerAnalyticsArchiveSync(
      accountScope: ProfileDocument.accountFor(user),
      active: active,
      fetchStatus: () => _access.ownerArchiveStatus(user),
      fetchDay: (day) => _access.ownerArchiveDay(user, day),
      fetchKeys: (day) => _access.ownerArchiveKeys(user, day),
      openCloud: () => _auth.openOwnerAnalyticsArchive(user, active: active),
    );
    _ownerArchive = archive;
    archive.start();
  }

  void _startProductAnalytics(MicrosoftUser user) {
    _stopProductAnalytics();
    if (!_analyticsEligible) return;
    final platform = kIsWeb
        ? ProductPlatform.web
        : switch (defaultTargetPlatform) {
            TargetPlatform.android => ProductPlatform.android,
            TargetPlatform.windows => ProductPlatform.windows,
            _ => null,
          };
    if (platform == null) return;
    bool active() =>
        mounted &&
        identical(_user, user) &&
        !_webExitInProgress &&
        !_signatureSigningOut;
    bool foreground() =>
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    final accountScope = ProfileDocument.accountFor(user);
    final endpoint = Uri.parse(AccessControl.centralAuthorityEndpoint);
    final transport = ProductAnalyticsChoiceTransport(
      endpoint: endpoint.replace(path: '/v1/analytics/preference'),
      token: () => _auth.admissionAccessTokenFor(user),
      active: active,
    );
    final controller = ProductAnalyticsChoiceController(
      accountScope: accountScope,
      request: transport.request,
      active: active,
      foreground: foreground,
      noticeVersion: 2,
    );
    _analyticsChoice = controller;
    var previouslyPermitted = false;
    controller.addListener(() {
      if (!active() || !identical(_analyticsChoice, controller)) return;
      final choice = controller.choice;
      final revision = choice?.revision;
      final permitted = revision != null && controller.permits(revision);
      final recovered = permitted && !previouslyPermitted;
      previouslyPermitted = permitted;
      if (controller.pendingWithdrawal || choice?.enabled == false) {
        _closeAnalyticsSession();
        final cleanupKey = controller.pendingWithdrawal
            ? 'pending'
            : 'off:$revision';
        if (_analyticsCleanupKey != cleanupKey) {
          _analyticsCleanupKey = cleanupKey;
          unawaited(
            ProductAnalyticsJournal.discardAccount(accountScope)
                .catchError((Object _) {}),
          );
        }
        return;
      }
      if (revision == null || !controller.permits(revision)) return;
      if (_sessionDetails == controller.detailsAllowed &&
          _analyticsSessionRevision == revision &&
          _productAnalytics != null) {
        if (recovered) unawaited(_productAnalytics!.flush());
        return;
      }
      _closeAnalyticsSession();
      _analyticsCleanupKey = null;
      try {
        final session = ProductAnalyticsSession(
          accountScope: accountScope,
          platform: platform,
          build: int.parse(JStudiosAppVersion.build),
          endpoint: endpoint.replace(path: '/v1/analytics/daily'),
          token: () => _auth.admissionAccessTokenFor(user),
          active: () => active() && identical(_analyticsChoice, controller),
          enabled: () => controller.permits(revision),
          consentRevision: revision,
          deviceProvider: () => readProductDevice(platform),
          diagnostics:
              controller.detailsAllowed &&
                  const bool.fromEnvironment('SKOLARY_DEVICE_DIAGNOSTICS')
              ? ProductDiagnosticsReader(platform).read
              : null,
          channel: productChannelForBuild(platform),
          foreground: foreground,
        );
        _sessionDetails = controller.detailsAllowed;
        _analyticsSessionRevision = revision;
        _productAnalytics = session;
        _revisionOwner?.center.setAnalyticsResult(
          (ok) => session.record(
            ok ? ProductMetric.syncOk : ProductMetric.syncError,
          ),
        );
        session.start();
      } catch (_) {
        _closeAnalyticsSession();
      }
    });
    controller.start();
  }

  void _closeAnalyticsSession() {
    _revisionOwner?.center.setAnalyticsResult(null);
    _productAnalytics?.close();
    _productAnalytics = null;
    _analyticsSessionRevision = null;
  }

  void _stopProductAnalytics() {
    _ownerArchive?.dispose();
    _ownerArchive = null;
    _analyticsChoice?.dispose();
    _analyticsChoice = null;
    _analyticsCleanupKey = null;
    _closeAnalyticsSession();
  }

  Future<void> _exitPrivateWebWorkspace() async {
    if (_webExitInProgress || !mounted) return;
    _stopProductAnalytics();
    final oldSettings = _settings;
    _revisionOwner?.revoke();
    _profileSync?.dispose();
    _profileSync = null;
    _profileSyncLoadFailed = false;
    setState(() {
      _revisionOwner = null;
      _revisionOnly = false;
      _webExitInProgress = true;
      _busy = true;
      _restoring = false;
      _user = null;
      _pendingUser = null;
      _pendingReceivePreference = null;
      _settings = null;
      _profile = null;
      _avatar = null;
      _adminPanelOpen = false;
      _restoreError = null;
      _error = null;
    });
    _licenseController.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldSettings?.dispose();
    });
    try {
      await finishPrivateBrowserExit(
        preventRestore: _auth.preventBrowserRestore,
        clearSession: _auth.signOut,
        restartDocument: () {
          final restart = widget.restartPrivateWebDocument;
          if (restart == null) throw StateError('Browser restart unavailable');
          restart();
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = LoginMessage.exitFailed);
      }
    }
  }

  Future<void> _signOut() async {
    if (_signatureSigningOut) return;
    _signatureSigningOut = true;
    _stopProductAnalytics();
    if (kIsWeb) {
      await _exitPrivateWebWorkspace();
      return;
    }
    try {
      await _auth.signOut();
    } catch (error) {
      _signatureSigningOut = false;
      if (!mounted) return;

      setState(() {
        _error = LoginMessage.logoutFailed;
      });

      return;
    }

    if (!mounted) return;

    final oldSettings = _settings;
    _profileSync?.dispose();
    _profileSync = null;
    _profileSyncLoadFailed = false;

    setState(() {
      _user = null;
      _revisionOwner = null;
      _revisionOnly = false;
      _pendingUser = null;
      _profile = null;
      _settings = null;
      _avatar = null;

      _adminPanelOpen = false;
      _busy = false;
      _restoring = false;
      _error = null;
      _restoreError = null;
    });

    _licenseController.clear();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldSettings?.dispose();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopProductAnalytics();
    _profileSync?.dispose();
    _settings?.dispose();
    _licenseController.dispose();
    _auth.dispose();

    super.dispose();
  }

  Future<PrivateWebReceiveResult> _receivePrivateWebSync({
    required bool interactive,
    required bool Function() sessionActive,
    required bool Function() mayImport,
  }) async {
    final user = _user;
    if (user == null || _revisionOnly) throw StateError('Workspace closed.');
    return _auth.receivePrivateWebSync(
      user,
      interactive: interactive,
      workspaceActive: () =>
          mounted &&
          !_webExitInProgress &&
          identical(_user, user) &&
          sessionActive(),
      mayImport: mayImport,
    );
  }

  Future<PrivateWebSyncInspection> _inspectPrivateWebSync() async {
    final user = _user;
    if (user == null ||
        _revisionOnly ||
        !kIsWeb ||
        !JStudiosAppVersion.privateWebSyncInspection) {
      throw StateError('Private web inspection unavailable.');
    }
    bool active() => mounted && !_webExitInProgress && identical(_user, user);
    return _auth.inspectPrivateWebSync(
      user,
      workspaceActive: active,
      readBaseline: () async {
        if (!active()) throw StateError('Workspace closed.');
        final store = await SqliteSyncStorage.openPrivate(
          JStudiosSchoolRepository.scopedFileName(user.tenantId, user.id),
        );
        try {
          if (!active()) throw StateError('Workspace closed.');
          return PrivateWebBaselineState(
            raw: await store.readBase(store.scope),
            pending: await store.readPendingWrite(store.scope) != null,
          );
        } finally {
          await store.close();
        }
      },
      readPendingRecovery: () async {
        if (!active()) throw StateError('Workspace closed.');
        final store = await SqliteSyncStorage.openPrivate(
          JStudiosSchoolRepository.scopedFileName(user.tenantId, user.id),
        );
        try {
          final intent = await store.readPendingWrite(store.scope);
          if (!active()) throw StateError('Workspace closed.');
          if (intent == null) return null;
          final saved = await store.readPendingBrowserRecovery(
            store.scope,
            intent,
          );
          if (!active()) throw StateError('Workspace closed.');
          return (intent: intent, local: saved.local, cloud: saved.cloud);
        } finally {
          await store.close();
        }
      },
      persistInitialBaseline: (bytes) async {
        if (!active()) throw StateError('Workspace closed.');
        final store = await SqliteSyncStorage.openPrivate(
          JStudiosSchoolRepository.scopedFileName(user.tenantId, user.id),
        );
        try {
          if (!active()) throw StateError('Workspace closed.');
          await store.prepareInitialBase(store.scope, bytes);
        } finally {
          await store.close();
        }
      },
      validateCloudSnapshot: (snapshot) async {
        if (!active()) throw StateError('Workspace closed.');
        final repository = await JStudiosSchoolRepository.open(
          tenantId: user.tenantId,
          userId: user.id,
        );
        try {
          if (!active() ||
              repository.accountScope !=
                  JStudiosSchoolRepository.scopedFileName(
                    user.tenantId,
                    user.id,
                  )) {
            throw StateError('Workspace changed.');
          }
          final local = JStudiosV080Snapshot(
            tables: await repository.exportSyncTables(),
          );
          if (!active()) throw StateError('Workspace closed.');
          await repository.validateBackupTables(
            snapshot.tables,
            expectedLocalFingerprint: local.fingerprint,
          );
        } finally {
          await repository.close();
        }
      },
      readLocal: () async {
        if (!active()) throw StateError('Workspace closed.');
        final repository = await JStudiosSchoolRepository.open(
          tenantId: user.tenantId,
          userId: user.id,
        );
        try {
          if (!active() ||
              repository.accountScope !=
                  JStudiosSchoolRepository.scopedFileName(
                    user.tenantId,
                    user.id,
                  )) {
            throw StateError('Workspace changed.');
          }
          return JStudiosV080Snapshot(
            tables: await repository.exportSyncTables(),
          );
        } finally {
          await repository.close();
        }
      },
    );
  }

  bool get _revisionPlatformSupported => kIsWeb
      ? MicrosoftAuthService.browserAuthProbe &&
            JStudiosAppVersion.privateWebManualSyncReview
      : RevisionStartupPolicy.nativeSupported &&
            !JStudiosAppVersion.nativePilotInspection;

  bool _canPrepareRevision(MicrosoftUser user) =>
      !_revisionOnly &&
      RevisionStartupPolicy.optInRequired &&
      RevisionStartupPolicy.permits(
        previewRequested: RevisionStartupPolicy.requested,
        writePreviewEnabled: RevisionAccountSyncPreview.enabled,
        supportedPlatform: _revisionPlatformSupported,
        accountScope: JStudiosSchoolRepository.scopedFileName(
          user.tenantId,
          user.id,
        ),
        authorizedScope: RevisionStartupPolicy.approvedScope,
      );

  // Called only after explicit confirmation and successful local writer drain.
  Future<void> _prepareRevisionDevice(MicrosoftUser expected) async {
    bool active() =>
        mounted &&
        identical(_user, expected) &&
        !_webExitInProgress &&
        _canPrepareRevision(expected);
    if (!active()) throw StateError('Revision preparation unavailable.');
    final scope = JStudiosSchoolRepository.scopedFileName(
      expected.tenantId,
      expected.id,
    );
    final state = await SqliteSyncStorage.inspectAccountRevision(
      schoolFileName: scope,
    );
    if (!active() || state != RevisionStartupStorage.unselected) {
      throw StateError('Revision preparation unavailable.');
    }
    final store = await SqliteSyncStorage.openAccountRevision(
      schoolFileName: scope,
      active: active,
    );
    try {
      if (!active()) throw StateError('Revision preparation unavailable.');
      await store.recordCutoverIntent(store.scope);
    } finally {
      await store.close();
    }
  }

  Widget _existingApplication() {
    if (kIsWeb && RevisionAccountSyncPreview.preflightOnly) {
      final center = _revisionOwner?.center;
      return MaterialApp(
        title: 'Skolary Alpha 10 Preflight',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          appBar: AppBar(
            title: const Text('Skolary | Alpha 10 Preflight'),
            actions: [
              TextButton(onPressed: _signOut, child: const Text('Abmelden')),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Isolierter Nur-Lesen-Test',
                      style: TextStyle(fontSize: 24),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Die Testdatenbank ist separat und kann leer sein. Eine Abweichung vom OneDrive-Datenstand ist dann erwartet. Keine Migration, kein Import, keine automatische Synchronisation.',
                    ),
                    const SizedBox(height: 24),
                    if (center == null)
                      const Text(
                        'Kontogebundener Preflight nicht verfuegbar. Keine Synchronisation gestartet.',
                      )
                    else
                      ListenableBuilder(
                        listenable: center,
                        builder: (context, child) =>
                            RevisionSyncPanel(center: center, language: 'de'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final user = _user;
    if (kIsWeb &&
        JStudiosAppVersion.pilotWeb &&
        user != null &&
        SignaturePortal.requested(Uri.base)) {
      return SignaturePortal(
        user: user,
        settings: _settings!,
        onSignOut: _signOut,
      );
    }
    final analytics = _analyticsChoice;
    final profileSync = _profileSync;
    return previous.SchulManagerApp(
      profileStatus:
          _profileSyncLoadFailed || profileSync?.remoteMissing == true
          ? ProfileUiMessage.syncUnavailable
          : profileSync == null
          ? ProfileUiMessage.photoLocal
          : profileSync.pending
          ? ProfileUiMessage.syncPending
          : ProfileUiMessage.photoSync,
      settings: _settings!,
      analyticsChoice: analytics,
      onProductMetric: analytics == null
          ? null
          : (metric) {
              if (identical(_analyticsChoice, analytics) &&
                  identical(_user, user)) {
                _productAnalytics?.record(metric);
              }
            },
      prepareRevision: user != null && _canPrepareRevision(user)
          ? () => _prepareRevisionDevice(user)
          : null,
      user: _user,
      profile: _profile,
      profilePhoto: _avatar,
      revisionOnly: _revisionOnly,
      revisionSync: _revisionOwner?.center,
      privateWebSyncInspect:
          !_revisionOnly &&
              kIsWeb &&
              JStudiosAppVersion.privateWebSyncInspection
          ? _inspectPrivateWebSync
          : null,
      privateWebReceive:
          !_revisionOnly && kIsWeb && JStudiosAppVersion.privateWebAutoReceive
          ? _receivePrivateWebSync
          : null,
      onSaveProfile: _saveProfile,
      onEditFullProfile: _editProfile,
      onSignOut: () {
        _signOut();
      },
      onOpenProfile: (innerContext, expandedSidebar) {
        _openProfileMenu(
          innerContext,
          desktop: expandedSidebar,
          scale: _settings!.uiScale,
        );
      },
    );
  }

  Future<void> _editProfile(BuildContext context, [ProfileField? field]) async {
    final user = _user;
    final sync = _profileSync;
    final u = ProfileUiStrings(_settings?.effectiveLanguage ?? 'de');
    if (_profileSyncLoadFailed || sync?.remoteMissing == true) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(u(ProfileUiMessage.syncUnavailable))),
      );
      return;
    }
    final conflicts = sync?.state.conflicts ?? const <ProfileField>{};
    if (sync != null && conflicts.isNotEmpty) {
      final conflictSnapshot = sync.state.encode();
      final keepLocal = await showDialog<Set<ProfileField>>(
        context: context,
        builder: (_) => ProfileConflictDialog(
          local: sync.state.draft,
          remote: sync.state.conflictRemote!,
          fields: conflicts,
          language: _settings?.effectiveLanguage ?? 'de',
        ),
      );
      if (!mounted ||
          !context.mounted ||
          keepLocal == null ||
          !identical(_user, user) ||
          !identical(_profileSync, sync)) {
        return;
      }
      // Conflict state may have changed while the dialog was open.
      if (sync.state.encode() != conflictSnapshot) {
        return;
      }
      try {
        await sync.resolve(keepLocal, expected: conflictSnapshot);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(u(ProfileUiMessage.syncUnavailable))),
          );
        }
        return;
      }
    }
    if (!mounted || !context.mounted || !identical(_user, user)) return;
    final editorBase = sync?.state.draft;
    final profile = _profile;

    if (profile == null) return;

    final result = await showDialog<ProfileEditResult>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return JStudiosProfileEditor(
          field: field,
          profile: profile,
          initialPhoto: _avatar,
          language: _settings?.effectiveLanguage ?? 'de',
          cloudProfile: sync != null,
          syncPending: sync?.pending ?? false,
          onSave: sync == null
              ? null
              : (draft) async {
                  if (!mounted ||
                      !identical(_user, user) ||
                      !identical(_profileSync, sync)) {
                    throw StateError('Profile workspace closed');
                  }
                  await _saveEditedProfile(draft, editorBase: editorBase);
                },
        );
      },
    );

    if (result == null ||
        !mounted ||
        !identical(_user, user) ||
        !identical(_profileSync, sync)) {
      return;
    }

    try {
      if (sync == null) {
        await _saveEditedProfile(result, editorBase: editorBase);
      }
    } catch (error) {
      if (!context.mounted) return;

      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            ProfileUiStrings(_settings?.effectiveLanguage ?? 'de')(
              ProfileUiMessage.saveFailed,
            ),
          ),
          content: SelectableText(error.toString()),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _copyAdminId(BuildContext context) async {
    final user = _user;
    if (user == null || !AccessControl.isAdmin(user) || kIsWeb) return;
    final id = user.id;

    await Clipboard.setData(ClipboardData(text: id));

    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Admin-Objekt-ID kopiert'),
        content: const Text(
          'Die Microsoft-Entra-Objekt-ID '
          'wurde in die Zwischenablage kopiert.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          ShellStrings(_settings?.effectiveLanguage ?? 'de')(
            ShellMessage.logoutQuestion,
          ),
        ),
        content: Text(
          ShellStrings(_settings?.effectiveLanguage ?? 'de')(
            kIsWeb ? ShellMessage.logoutWeb : ShellMessage.logoutNative,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(
              ProfileUiStrings(_settings?.effectiveLanguage ?? 'de')(
                ProfileUiMessage.cancel,
              ),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              ShellStrings(_settings?.effectiveLanguage ?? 'de')(
                ShellMessage.logout,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await _signOut();
    }
  }

  Widget _menuItem(String value, IconData icon, String label) {
    return Row(
      children: [
        Icon(icon, size: 21),
        const SizedBox(width: 14),
        Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
      ],
    );
  }

  Widget _menuAvatar() {
    final colors = Theme.of(context).colorScheme;

    return CircleAvatar(
      radius: 22,
      backgroundColor: colors.surfaceContainerHigh,
      foregroundImage: _avatar == null ? null : MemoryImage(_avatar!),
      child: _avatar == null
          ? Icon(Icons.person_outline_rounded, color: colors.onSurfaceVariant)
          : null,
    );
  }

  Future<void> _openProfileMenu(
    BuildContext context, {
    required bool desktop,
    required double scale,
  }) async {
    final user = _user;

    if (user == null) return;

    final isAdmin = !kIsWeb && AccessControl.isAdmin(user);
    final size = MediaQuery.sizeOf(context);

    final left = desktop ? 8.0 : (size.width - 280).clamp(8.0, size.width);

    final top = desktop
        ? (size.height - 75 * scale).clamp(0.0, size.height).toDouble()
        : (size.height - 90).clamp(0.0, size.height).toDouble();

    final selected = await showJStudiosProfileMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        left.toDouble(),
        top,
        desktop
            ? (size.width - 205 * scale).clamp(0.0, size.width).toDouble()
            : 8,
        8,
      ),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          child: Row(
            children: [
              _menuAvatar(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _profile?.displayName ?? user.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      user.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'profile',
          child: _menuItem(
            'profile',
            Icons.manage_accounts_outlined,
            ShellStrings(_settings?.effectiveLanguage ?? 'de')(
              ShellMessage.editProfile,
            ),
          ),
        ),
        if (isAdmin) ...[
          PopupMenuItem<String>(
            value: 'admin',
            child: _menuItem(
              'admin',
              Icons.admin_panel_settings_outlined,
              'JStudios Admin Panel',
            ),
          ),
          PopupMenuItem<String>(
            value: 'oid',
            child: _menuItem(
              'oid',
              Icons.fingerprint,
              'Admin-Objekt-ID kopieren',
            ),
          ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'logout',
          child: _menuItem(
            'logout',
            Icons.logout,
            ShellStrings(_settings?.effectiveLanguage ?? 'de')(
              ShellMessage.logout,
            ),
          ),
        ),
      ],
    );

    if (!mounted || !context.mounted) return;

    switch (selected) {
      case 'profile':
        await _editProfile(context);
      case 'admin':
        if (!isAdmin || _user != user) return;
        setState(() {
          _adminPanelOpen = true;
        });
      case 'oid':
        if (!isAdmin || _user != user) return;
        await _copyAdminId(context);
      case 'logout':
        await _confirmLogout(context);
      default:
        break;
    }
  }

  // Unsichtbare Klickzone ueber dem bisherigen
  // Profilbereich. Das bestehende Design
  // in app/app_shell.dart bleibt erhalten.

  Widget _application() {
    final user = _user!;

    final content = Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (widget.reportPrivateWebLanguage != null)
            ListenableBuilder(
              listenable: _settings!,
              child: _existingApplication(),
              builder: (context, child) {
                widget.reportPrivateWebLanguage!(_settings!.effectiveLanguage);
                return child!;
              },
            )
          else
            _existingApplication(),
          if (!kIsWeb &&
              !AccessControl.testerBuild &&
              _adminPanelOpen &&
              AccessControl.isAdmin(user))
            Positioned.fill(
              child: ListenableBuilder(
                listenable: _settings!,
                builder: (context, _) {
                  final settings = _settings!;
                  return JStudiosAdminPanel(
                    ownerNavigator: _ownerNavigator,
                    settings: settings,
                    language: settings.effectiveLanguage,
                    admin: user,
                    workspaceTheme:
                        previous.SchulManagerApp.buildThemeForSettings(
                          settings,
                          Brightness.light,
                        ),
                    workspaceDarkTheme:
                        previous.SchulManagerApp.buildThemeForSettings(
                          settings,
                          Brightness.dark,
                          oled: settings.themeMode == AppThemeMode.oled,
                        ),
                    workspaceThemeMode: switch (settings.themeMode) {
                      AppThemeMode.system => ThemeMode.system,
                      AppThemeMode.light => ThemeMode.light,
                      AppThemeMode.dark || AppThemeMode.oled => ThemeMode.dark,
                    },
                    access: _access,
                    archive: _ownerArchive,
                    directoryLookup: AccessControl.directoryAdmissionEnabled
                        ? (address) => _auth.lookupPilotDirectoryAccount(
                            user,
                            address,
                            active: () =>
                                mounted &&
                                _adminPanelOpen &&
                                identical(_user, user) &&
                                !_signatureSigningOut &&
                                !_webExitInProgress,
                          )
                        : null,
                    onClose: () {
                      setState(() {
                        _adminPanelOpen = false;
                      });
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
    if (!JStudiosAppVersion.signatureCloudEnabled ||
        (kIsWeb && !JStudiosAppVersion.pilotWeb)) {
      return content;
    }
    bool active() =>
        mounted &&
        identical(_user, user) &&
        !_webExitInProgress &&
        !_signatureSigningOut;
    if (JStudiosAppVersion.signatureV3Enabled) {
      return SignatureV3Host(
        key: ValueKey('signature-v3-${user.tenantId}-${user.id}'),
        user: user,
        sessionActive: active,
        openCloud: (lease) =>
            _auth.openSignatureV3Cloud(user, active: () => active() && lease()),
        child: content,
      );
    }
    return SignatureSyncHost(
      key: ValueKey('signature-sync-${user.tenantId}-${user.id}'),
      user: user,
      sessionActive: active,
      openCloud: (interactive, lease) => _auth.openSignatureCloud(
        user,
        interactive: interactive,
        active: () => active() && lease(),
      ),
      child: content,
    );
  }

  Widget _loginScreen() {
    final pending = _pendingUser;
    final language = LoginLanguagePreference.resolve(
      _loginLanguage,
      WidgetsBinding.instance.platformDispatcher.locale.languageCode,
    );
    widget.reportPrivateWebLanguage?.call(language);
    final t = LoginStrings(language);

    final loginContent = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_firstRunSession && !_firstLanguageEnabled)
          const SkolaryWordmark(width: 240)
        else if (_firstRunSession)
          Text(
            OobeStrings(language)(OobeMessage.connect),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        if (JStudiosAppVersion.developerBadge) ...[
          const SizedBox(height: 8),
          const Text(JStudiosAppVersion.release),
        ],
        const SizedBox(height: 16),
        InputDecorator(
          decoration: InputDecoration(labelText: t(LoginMessage.language)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: const ValueKey('skolary-login-language'),
              isExpanded: true,
              value: _loginLanguage,
              items: [
                DropdownMenuItem(
                  value: 'system',
                  child: Text(t(LoginMessage.system)),
                ),
                for (final entry in AppStrings.languageNames.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: _busy || _restoring ? null : _selectLoginLanguage,
            ),
          ),
        ),
        const SizedBox(height: 24),

        if (_webExitInProgress) ...[
          Text(t(LoginMessage.exit)),
        ] else if (_restoring) ...[
          const CircularProgressIndicator(),
          const SizedBox(height: 18),
          Text(t(LoginMessage.restore), textAlign: TextAlign.center),
        ] else if (pending == null) ...[
          Text(t(LoginMessage.welcome), textAlign: TextAlign.center),
          if (kIsWeb) ...[
            const SizedBox(height: 8),
            Text(t(LoginMessage.internet), textAlign: TextAlign.center),
          ],
          if (LegalReleaseBundle.enabled) ...[
            const SizedBox(height: 12),
            Text(
              LegalStrings(language)(LegalMessage.preAuthNotice),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            key: const ValueKey('login-microsoft'),
            onPressed: _busy
                ? null
                : () => _signIn(
                    connectOneDrive: kIsWeb && JStudiosAppVersion.pilotWeb,
                  ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_busy)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    const Icon(Icons.login),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _busy
                          ? t(LoginMessage.busy)
                          : kIsWeb && JStudiosAppVersion.pilotWeb
                          ? t(LoginMessage.loginCloud)
                          : t(LoginMessage.login),
                      textAlign: TextAlign.center,
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (kIsWeb && JStudiosAppVersion.pilotWeb) ...[
            TextButton(
              onPressed: _busy ? null : () => _signIn(),
              child: Text(t(LoginMessage.noCloud)),
            ),
            Text(t(LoginMessage.stay), textAlign: TextAlign.center),
          ],
          if (_restoreError != null) ...[
            const SizedBox(height: 20),
            const Icon(Icons.wifi_off_outlined, color: Colors.orangeAccent),
            const SizedBox(height: 8),
            Text(
              t(_restoreError!),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _restoreSession,
              icon: const Icon(Icons.refresh_outlined),
              label: Text(t(LoginMessage.retry)),
            ),
          ],
        ] else ...[
          const Icon(Icons.lock_outline, size: 38),
          const SizedBox(height: 12),
          Text(
            t(LoginMessage.approval),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Text(t(LoginMessage.signedIn)),
          const SizedBox(height: 6),
          SelectableText(pending.email, textAlign: TextAlign.center),
          const SizedBox(height: 16),

          if (!_access.hasTrustedPublicKey)
            Text(t(LoginMessage.missingKey), textAlign: TextAlign.center)
          else if (AccessControl.accountAdmissionEnabled) ...[
            if (_error == null)
              Text(
                t(LoginMessage.admissionDenied),
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _busy ? null : _activateLicense,
              icon: const Icon(Icons.refresh),
              label: Text(t(LoginMessage.retry)),
            ),
          ] else ...[
            Text(t(LoginMessage.inviteHint), textAlign: TextAlign.center),
            const SizedBox(height: 14),
            TextField(
              controller: _licenseController,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: t(LoginMessage.invite),
                prefixIcon: const Icon(Icons.vpn_key_outlined),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _busy ? null : _activateLicense,
              icon: const Icon(Icons.verified_user_outlined),
              label: Text(t(LoginMessage.activate)),
            ),
          ],

          const SizedBox(height: 12),
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    if (kIsWeb) {
                      _signOut();
                    } else {
                      setState(() {
                        _pendingUser = null;
                        _error = null;
                      });
                    }
                  },
            child: Text(t(LoginMessage.switchAccount)),
          ),
        ],

        if (_legalFailure != null) ...[
          const SizedBox(height: 18),
          Text(
            LegalStrings(language)(
              _legalFailure == LegalEntryOutcome.declined
                  ? LegalMessage.declined
                  : LegalMessage.unavailable,
            ),
            textAlign: TextAlign.center,
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 18),
          SelectableText(
            t(_error!),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              key: const ValueKey('preauth-privacy'),
              onPressed: _busy
                  ? null
                  : () => _readPreAuthDocument(
                      LegalDocumentKind.privacy,
                      language,
                    ),
              child: Text(t(LoginMessage.privacy)),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () =>
                        _readPreAuthDocument(LegalDocumentKind.terms, language),
              child: Text(t(LoginMessage.terms)),
            ),
            if (WebSourceOffer.available) WebSourceOffer(language: language),
          ],
        ),
      ],
    );

    return MaterialApp(
      navigatorKey: _loginNavigator,
      builder: windowsCaptionBuilder,
      locale: Locale(language == 'lb' ? 'de' : language),
      supportedLocales: const [
        Locale('de'),
        Locale('en'),
        Locale('ru'),
        Locale('pl'),
        Locale('tr'),
        Locale('uk'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: SkolaryBrand.appTitle,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF4778DF),
        brightness: Brightness.light,
      ),
      darkTheme: _earlyChoice != null
          ? firstRunTheme(firstRunPalette(_earlyChoice?.preset))
          : ThemeData(
              useMaterial3: true,
              colorSchemeSeed: const Color(0xFF4778DF),
              brightness: Brightness.dark,
            ),
      themeMode: _firstRunSession ? ThemeMode.dark : ThemeMode.system,
      home: _chooseInitialLanguage
          ? InitialLanguageScreen(
              selected: language,
              legalGate: LegalReleaseBundle.enabled,
              saving: _initialLanguageSaving,
              failed: _initialLanguageFailed,
              onSelect: (value) => setState(() {
                _loginLanguage = value;
                _initialLanguageFailed = false;
              }),
              onContinue: _confirmInitialLanguage,
            )
          : _chooseInitialDesign
          ? OobeGuide(
              language: language,
              setupMode: true,
              legalGate: LegalReleaseBundle.enabled,
              appearanceOnly: true,
              appearanceBusy: _initialLanguageSaving,
              initialChoice: _earlyChoice,
              onAppearanceComplete: _confirmInitialDesign,
              onAppearanceBack: () {
                if (_initialLanguageSaving) return;
                setState(() {
                  _chooseInitialDesign = false;
                  _chooseInitialLanguage = true;
                });
              },
            )
          : _firstLanguageEnabled
          ? FirstRunFrame(
              language: language,
              step: _firstRunSession ? (_earlyChoice == null ? 2 : 3) : 0,
              palette: _earlyChoice == null
                  ? null
                  : firstRunPalette(_earlyChoice?.preset),
              total: LegalReleaseBundle.enabled ? 6 : 5,
              information: _firstRunSession
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Center(
                          child: Icon(Icons.cloud_outlined, size: 72),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          OobeStrings(language)(OobeMessage.dataBody),
                          style: const TextStyle(
                            fontSize: 16,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    )
                  : null,
              content: loginContent,
              actions: [
                if (_firstRunSession &&
                    !_busy &&
                    !_restoring &&
                    !_webExitInProgress &&
                    pending == null)
                  OutlinedButton(
                    key: const ValueKey('first-run-account-back'),
                    onPressed: () =>
                        setState(() => _chooseInitialDesign = true),
                    child: Text(OobeStrings(language)(OobeMessage.back)),
                  ),
              ],
            )
          : Scaffold(
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 510),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: loginContent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    widget.reportPrivateWebUpdateSafe?.call(
      _user == null &&
          _pendingUser == null &&
          !_busy &&
          !_restoring &&
          !_webExitInProgress,
    );
    _reportSetupVisibility();
    return SetupVisibilityScope(
      onChange: _setupRouteChanged,
      child: _user != null && _profile != null && _settings != null
          ? _application()
          : SkolaryWordmarkScope(session: _brandSession, child: _loginScreen()),
    );
  }
}
