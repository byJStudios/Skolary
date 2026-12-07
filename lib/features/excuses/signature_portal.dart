import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_settings.dart';
import '../../core/app_version.dart';
import '../../core/updates/ota_install_preparation.dart';
import '../../core/updates/profile_update_activity.dart';
import '../../data/school_repository.dart';
import '../settings/web_workspace_update_host.dart';
import 'signature_v3_controller.dart';
import 'signature_sync_controller.dart';
import 'signature_v3_store.dart';
import '../../core/excuse_strings.dart';
import '../../core/microsoft_user.dart';
import '../../core/shell_strings.dart';
import '../../shared/widgets/skolary_wordmark.dart';
import 'signatures.dart';
import 'signature_templates.dart';

/// Uses the same access gate, identity, legal acceptance and storage lease as
/// the normal PWA. No school navigation or separate Microsoft registration.
class SignaturePortal extends StatelessWidget {
  const SignaturePortal({
    super.key,
    required this.user,
    required this.settings,
    required this.onSignOut,
  });
  final MicrosoftUser user;
  final AppSettingsController settings;
  final VoidCallback onSignOut;

  static bool requested(Uri uri) =>
      uri.path == '/private-preview/' &&
      uri.queryParametersAll['view']?.length == 1 &&
      uri.queryParameters['view'] == 'signatures';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final language = settings.effectiveLanguage;
      final t = ExcuseStrings(language);
      final colors = ColorScheme.fromSeed(
        seedColor: const Color(0xffaab8ff),
        brightness: Brightness.dark,
        surface: const Color(0xff131317),
      );
      return MaterialApp(
        title: 'Skolary | ${t(ExcuseMessage.settingsTitle)}',
        debugShowCheckedModeBanner: false,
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
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: colors,
          scaffoldBackgroundColor: Colors.black,
        ),
        home: Builder(
          builder: (context) {
            final signature = context
                .getInheritedWidgetOfExactType<SignatureV3Scope>()
                ?.notifier;
            final legacy = context
                .getInheritedWidgetOfExactType<SignatureSyncScope>()
                ?.notifier;
            bool active() =>
                context.mounted &&
                kIsWeb &&
                JStudiosAppVersion.pilotWeb &&
                (JStudiosAppVersion.signatureV3Enabled
                    ? signature != null
                    : legacy != null);
            return WebWorkspaceUpdateHost(
              enabled: active(),
              language: language,
              workspaceActive: active,
              prepare: (stillSafe, verify) => prepareOtaWorkspace(
                syncParticipants: [
                  if (signature != null) signature.pauseForUpdate,
                  if (legacy != null) legacy.pauseForUpdate,
                ],
                storageParticipants: [
                  if (!JStudiosAppVersion.parallelSignaturePortalPreview)
                    () => JStudiosSchoolRepository.pauseForUpdate(
                      user.tenantId,
                      user.id,
                    ),
                  settings.pauseForUpdate,
                  if (!JStudiosAppVersion.parallelSignaturePortalPreview)
                    () => ProfileUpdateActivity.pauseForUpdate(user),
                  JStudiosSignatureV3Store.forUser(user).pauseForUpdate,
                  JStudiosSignatureVault.forUser(user).pauseForUpdate,
                ],
                stillSafe: () => active() && stillSafe(),
                verifyArtifact: verify,
              ),
              child: Scaffold(
                appBar: AppBar(
                  backgroundColor: Colors.black,
                  title: const SkolaryWordmark(width: 126),
                  actions: [
                    IconButton(
                      tooltip: t(ExcuseMessage.signatureCloudBack),
                      onPressed: () => launchUrl(
                        Uri.base.replace(queryParameters: const {}),
                        webOnlyWindowName: '_self',
                      ),
                      icon: const Icon(Icons.home_outlined),
                    ),
                    IconButton(
                      tooltip: ShellStrings(language)(ShellMessage.logout),
                      onPressed: onSignOut,
                      icon: const Icon(Icons.logout),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
                body: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: [
                          Text(
                            t(ExcuseMessage.settingsTitle),
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(color: Colors.white),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            t(
                              SignatureTemplates.automatic
                                  ? ExcuseMessage.signatureV3SettingsHint
                                  : ExcuseMessage.settingsHint,
                            ),
                            style: const TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 16),
                          Card(
                            color: const Color(0xff131317),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: JStudiosSignatureSettings(
                                key: ValueKey(
                                  'portal-${user.tenantId}-${user.id}',
                                ),
                                user: user,
                                language: language,
                                portal: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
}
