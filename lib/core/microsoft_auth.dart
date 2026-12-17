import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart' as sqlite;

import '../data/sync/tenant_safe_sync_probe.dart';
import '../data/sync/revision_probe_scenario.dart';
import '../data/sync/revision_probe_transport.dart';
import '../data/sync/revision_owned_session.dart';

import 'microsoft_user.dart';
import 'pilot_directory_lookup.dart';
import 'app_version.dart';
import '../data/sync/private_web_sync_inspector.dart';
import '../data/sync/private_web_write_recovery.dart';
import '../data/sync/private_web_sync_baseline.dart';
import '../data/sync/private_web_receive_service.dart';
import '../data/storage/sqlite_sync_storage.dart';
import '../data/school_repository.dart';
import '../domain/sync/snapshot_protocol.dart';
import '../domain/signature_cloud_protocol.dart';
import '../features/excuses/signature_v3_sync.dart';
import 'microsoft_session_exception.dart';
import 'platform/microsoft_interactive_unsupported.dart'
    if (dart.library.io) 'platform/microsoft_interactive_native.dart'
    as interactive;
import 'platform/native_errors.dart';
import 'platform/browser_identity_session.dart';
import 'platform/appfolder_capability_probe.dart';
import 'platform/browser_appfolder_file_probe.dart';
import 'platform/browser_identity_transport_stub.dart'
    if (dart.library.js_interop) 'platform/browser_identity_transport_web.dart'
    as browser;

export 'microsoft_session_exception.dart';

export 'microsoft_user.dart';

// Skolary by JStudios
// Version 0.3.4 - Microsoft Session Management

// Austauschbarer Sitzungsspeicher.
// In der echten App wird FlutterSecureStorage verwendet.
// Automatische Tests koennen einen In-Memory-Speicher nutzen.
abstract class MicrosoftSessionStore {
  Future<String?> read();

  Future<void> write(String value);

  Future<void> clear();
}

class SecureMicrosoftSessionStore implements MicrosoftSessionStore {
  SecureMicrosoftSessionStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'jstudios.microsoft.session.v1';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() {
    return _storage.read(key: _key);
  }

  @override
  Future<void> write(String value) {
    return _storage.write(key: _key, value: value);
  }

  @override
  Future<void> clear() {
    return _storage.delete(key: _key);
  }
}

// Die gespeicherte Identitaet wird NICHT allein
// als Beweis fuer eine gueltige Anmeldung verwendet.
//
// Beim Wiederherstellen muss Microsoft Graph
// die Identitaet erneut bestaetigen.
class CachedMicrosoftSession {
  const CachedMicrosoftSession({
    required this.tenantId,
    required this.userId,
    required this.refreshToken,
  });

  final String tenantId;
  final String userId;
  final String refreshToken;

  Map<String, dynamic> toJson() => {
    'version': 1,
    'tenantId': tenantId,
    'userId': userId,
    'refreshToken': refreshToken,
  };

  factory CachedMicrosoftSession.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unbekannte Sitzungsversion.');
    }

    final tenant = json['tenantId'];
    final user = json['userId'];
    final token = json['refreshToken'];

    if (tenant is! String ||
        tenant.isEmpty ||
        user is! String ||
        user.isEmpty ||
        token is! String ||
        token.isEmpty) {
      throw const FormatException('Unvollstaendige Microsoft-Sitzung.');
    }

    return CachedMicrosoftSession(
      tenantId: tenant,
      userId: user,
      refreshToken: token,
    );
  }
}

class MicrosoftAuthService {
  MicrosoftAuthService({
    MicrosoftSessionStore? sessionStore,
    http.Client? client,
  }) : _sessionStore = sessionStore ?? SecureMicrosoftSessionStore(),
       _client = client ?? http.Client();

  static const String clientId = String.fromEnvironment(
    'SKOLARY_MS_CLIENT_ID',
    defaultValue: '33333333-3333-4333-8333-333333333333',
  );

  static const String tenantId = String.fromEnvironment(
    'SKOLARY_MS_TENANT_ID',
    defaultValue: '44444444-4444-4444-8444-444444444444',
  );

  // offline_access ist fuer Refresh-Tokens notwendig.
  static const String scopes =
      'openid profile offline_access '
      'User.Read Files.ReadWrite.AppFolder';

  final MicrosoftSessionStore _sessionStore;
  final http.Client _client;

  // Only an explicitly built private browser auth probe may enable this
  // adapter. The application entry point does not enable web access yet.
  static const browserAuthProbe = bool.fromEnvironment(
    'SKOLARY_BROWSER_AUTH_PROBE',
  );
  BrowserIdentitySession? _browserSession;
  bool get browserSessionVerified => _browserSession?.verifiedUser != null;
  bool browserIdentityMatches(MicrosoftUser expected) {
    final actual = _browserSession?.verifiedUser;
    return actual != null &&
        actual.id == expected.id &&
        actual.tenantId == expected.tenantId;
  }

  Future<void> preventBrowserRestore() =>
      _requireBrowserSession().preventRestore();

  BrowserIdentitySession _requireBrowserSession() {
    if (!browserAuthProbe) {
      throw const MicrosoftSessionException(
        'Browser-Anmeldung noch nicht freigegeben.',
      );
    }
    final transport = browser.createBrowserIdentityTransport();
    if (transport == null) {
      throw const MicrosoftSessionException(
        'Browser-Anmeldung nicht verfügbar.',
      );
    }
    return _browserSession ??= BrowserIdentitySession(
      transport: transport,
      expectedTenant: tenantId,
      verifyGraph: _readMicrosoftUser,
    );
  }

  RevisionOwnedSession? _revisionOwner;
  Future<RevisionOwnedSession>? _revisionOpening;
  bool _revisionClosing = false, _revisionDisposed = false;
  int _revisionGeneration = 0;
  bool _sessionSaved = false;
  String? _graphToken;
  String? _graphSessionDigest;
  DateTime? _graphExpiresAt;

  // Native auth service instances share one secure session record. Serialize
  // refresh/read/rotate transactions across them, not just within an instance.
  // Injected stores remain isolated from one another in tests.
  static final _nativeSessionTails = <Object, Future<void>>{};

  Object get _nativeSessionKey => _sessionStore is SecureMicrosoftSessionStore
      ? SecureMicrosoftSessionStore
      : _sessionStore;

  Future<T> _withNativeSessionLock<T>(Future<T> Function() work) async {
    final key = _nativeSessionKey;
    final previous = _nativeSessionTails[key];
    final done = Completer<void>();
    _nativeSessionTails[key] = done.future;
    try {
      if (previous != null) await previous;
      return await work();
    } finally {
      if (identical(_nativeSessionTails[key], done.future)) {
        _nativeSessionTails.remove(key);
      }
      done.complete();
    }
  }

  void invalidateGraphToken() {
    _graphToken = null;
    _graphSessionDigest = null;
    _graphExpiresAt = null;
  }

  bool get sessionSaved => _sessionSaved;

  Uri get _tokenEndpoint =>
      Uri.https('login.microsoftonline.com', '/$tenantId/oauth2/v2.0/token');

  Uri get _graphEndpoint => Uri.https('graph.microsoft.com', '/v1.0/me', {
    r'$select': 'id,displayName,userPrincipalName,mail',
  });

  Map<String, dynamic> _readObject(String body) {
    final decoded = jsonDecode(body);

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unerwartete Antwort von Microsoft.');
    }

    return decoded;
  }

  Future<Map<String, dynamic>> _exchangeCode({
    required String code,
    required String verifier,
    required String redirectUri,
  }) async {
    final response = await _client
        .post(
          _tokenEndpoint,
          body: {
            'client_id': clientId,
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirectUri,
            'code_verifier': verifier,
            'scope': scopes,
          },
        )
        .timeout(const Duration(seconds: 30));

    if (response.statusCode != 200) {
      // Niemals den gesamten Token-Response ausgeben.
      throw MicrosoftSessionException(
        'Microsoft-Anmeldung fehlgeschlagen '
        '(HTTP ${response.statusCode}). '
        'Bitte erneut versuchen.',
      );
    }

    return _readObject(response.body);
  }

  Future<MicrosoftUser> _readMicrosoftUser(String accessToken) async {
    final response = await _client
        .get(
          _graphEndpoint,
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 30));

    if (response.statusCode != 200) {
      throw MicrosoftSessionException(
        'Die Microsoft-Identitaet konnte nicht '
        'geprueft werden '
        '(Graph HTTP ${response.statusCode}).',
      );
    }

    final data = _readObject(response.body);

    final id = data['id'];
    final login = data['userPrincipalName'] ?? data['mail'];

    if (id is! String || id.isEmpty || login is! String || login.isEmpty) {
      throw const MicrosoftSessionException(
        'Microsoft Graph hat eine '
        'unvollstaendige Identitaet geliefert.',
      );
    }

    final display = data['displayName'];

    return MicrosoftUser(
      id: id,
      tenantId: tenantId,
      email: login,
      displayName: display is String && display.isNotEmpty ? display : login,
    );
  }

  Future<void> _saveSession({
    required MicrosoftUser user,
    required String refreshToken,
  }) async {
    final session = CachedMicrosoftSession(
      tenantId: user.tenantId,
      userId: user.id,
      refreshToken: refreshToken,
    );

    await _sessionStore.write(jsonEncode(session.toJson()));

    _sessionSaved = true;
  }

  /// The platform handles interactive authorization only. The verified Graph
  /// identity and the existing session persistence remain in this service.
  Future<MicrosoftUser> signIn({bool connectOneDrive = false}) {
    if (kIsWeb) {
      return _requireBrowserSession().signIn(
        connectOneDrive: connectOneDrive && JStudiosAppVersion.pilotWeb,
      );
    }
    return interactive.signInWithPlatform(
      clientId: clientId,
      tenantId: tenantId,
      scopes: scopes,
      exchangeCode: _exchangeCode,
      readUser: _readMicrosoftUser,
      saveSession:
          ({required MicrosoftUser user, required String refreshToken}) =>
              _withNativeSessionLock(
                () => _saveSession(user: user, refreshToken: refreshToken),
              ),
      clearSession: () => _withNativeSessionLock(() async {
        await _sessionStore.clear();
        _sessionSaved = false;
      }),
    );
  }

  // Stellt die Microsoft-Sitzung ohne Browser wieder her.
  //
  // Wichtig:
  // Das gespeicherte Benutzerobjekt wird nicht vertraut.
  // Nach der Token-Erneuerung wird Graph /me aufgerufen.
  Future<MicrosoftUser?> restoreSession() async {
    if (kIsWeb) {
      return browserAuthProbe ? _requireBrowserSession().restore() : null;
    }
    return _withNativeSessionLock(_restoreNativeSession);
  }

  Future<MicrosoftUser?> _restoreNativeSession() async {
    final stored = await _sessionStore.read();

    if (stored == null || stored.isEmpty) {
      _sessionSaved = false;
      return null;
    }

    late final CachedMicrosoftSession session;

    try {
      session = CachedMicrosoftSession.fromJson(_readObject(stored));
    } catch (_) {
      await _sessionStore.clear();
      _sessionSaved = false;
      return null;
    }

    if (session.tenantId.toLowerCase() != tenantId.toLowerCase()) {
      await _sessionStore.clear();
      _sessionSaved = false;
      return null;
    }

    try {
      final response = await _client
          .post(
            _tokenEndpoint,
            body: {
              'client_id': clientId,
              'grant_type': 'refresh_token',
              'refresh_token': session.refreshToken,
              'scope': scopes,
            },
          )
          .timeout(const Duration(seconds: 30));

      // Abgelehnte oder widerrufene Refresh-Tokens
      // erfordern eine neue interaktive Anmeldung.
      if (response.statusCode == 400 ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        await _sessionStore.clear();
        _sessionSaved = false;
        return null;
      }

      if (response.statusCode != 200) {
        throw MicrosoftSessionException(
          'Microsoft ist momentan nicht erreichbar '
          '(HTTP ${response.statusCode}). '
          'Bitte die Sitzung erneut pruefen.',
        );
      }

      final data = _readObject(response.body);

      final accessToken = data['access_token'];

      if (accessToken is! String || accessToken.isEmpty) {
        throw const MicrosoftSessionException(
          'Microsoft hat kein gueltiges '
          'Zugriffstoken geliefert.',
        );
      }

      final user = await _readMicrosoftUser(accessToken);

      // Verhindert den unbemerkten Wechsel
      // zu einem anderen Microsoft-Konto.
      if (user.id.toLowerCase() != session.userId.toLowerCase()) {
        await _sessionStore.clear();
        _sessionSaved = false;
        return null;
      }

      final rotated = data['refresh_token'];

      final nextRefreshToken = rotated is String && rotated.isNotEmpty
          ? rotated
          : session.refreshToken;

      await _saveSession(user: user, refreshToken: nextRefreshToken);

      return user;
    } on TimeoutException {
      throw const MicrosoftSessionException(
        'Zeitueberschreitung bei Microsoft. '
        'Bitte Internetverbindung pruefen '
        'und erneut versuchen.',
      );
    } catch (error) {
      if (isSocketFailure(error)) {
        throw const MicrosoftSessionException(
          'Keine Netzwerkverbindung zu Microsoft. '
          'Die gespeicherte Sitzung bleibt erhalten.',
        );
      }
      if (error is http.ClientException) {
        throw const MicrosoftSessionException(
          'Netzwerkfehler bei der Sitzungspruefung. '
          'Die gespeicherte Sitzung bleibt erhalten.',
        );
      }
      rethrow;
    }
  }

  /// A short-lived Graph access token, obtained from the existing secure
  /// refresh token. No access token is persisted or printed to log files.
  void _requireAppFolderProbe() {
    if (!kIsWeb ||
        !browserAuthProbe ||
        !const bool.fromEnvironment('SKOLARY_APPFOLDER_PROBE')) {
      throw const MicrosoftSessionException(
        'AppFolder-Pruefstand nicht freigegeben.',
      );
    }
  }

  /// Explicitly initiated by the isolated capability fixture, not sync.
  Future<void> authorizeBrowserAppFolderProbe(MicrosoftUser expected) async {
    _requireAppFolderProbe();
    await _requireBrowserSession().acquireAppFolderToken(
      expected,
      interactive: true,
    );
  }

  Future<int> checkBrowserAppFolderProbe(MicrosoftUser expected) async {
    _requireAppFolderProbe();
    final token = await _requireBrowserSession().acquireAppFolderToken(
      expected,
    );
    return AppFolderCapabilityProbe(_client).check(token);
  }

  /// Explicit synthetic file roundtrip, never used by the sync coordinator.
  Future<String> runBrowserAppFolderFileProbe(
    MicrosoftUser expected,
    String nonce,
  ) async {
    _requireAppFolderProbe();
    final token = await _requireBrowserSession().acquireAppFolderToken(
      expected,
    );
    return BrowserAppFolderFileProbe(_client).run(token, nonce: nonce);
  }

  Future<String> verifyBrowserAppFolderFileProbe(
    MicrosoftUser expected,
    String nonce,
  ) async {
    _requireAppFolderProbe();
    final token = await _requireBrowserSession().acquireAppFolderToken(
      expected,
    );
    return BrowserAppFolderFileProbe(_client)
        .verifyExisting(token, nonce: nonce);
  }

  Future<AppFolderRaceResult> runBrowserAppFolderRaceProbe(
    MicrosoftUser expected,
    String nonce,
  ) async {
    _requireAppFolderProbe();
    final token = await _requireBrowserSession().acquireAppFolderToken(
      expected,
    );
    return BrowserAppFolderFileProbe(_client).runRace(token, nonce: nonce);
  }

  Future<String> verifyBrowserAppFolderRaceProbe(
    MicrosoftUser expected,
    String nonce,
  ) async {
    _requireAppFolderProbe();
    final token = await _requireBrowserSession().acquireAppFolderToken(
      expected,
    );
    return BrowserAppFolderFileProbe(_client)
        .verifyExistingRace(token, nonce: nonce);
  }

  /// The access gate reuses the verified session. Stable writes require
  /// the reviewed canonical-origin configuration; the compile-only lane
  /// admits exclusively the synthetic integration identity.
  Future<PrivateWebReceiveResult> receivePrivateWebSync(
    MicrosoftUser expected, {
    required bool interactive,
    required bool Function() workspaceActive,
    required bool Function() mayImport,
  }) async {
    if (!kIsWeb ||
        !browserAuthProbe ||
        !JStudiosAppVersion.privateWebAutoReceive ||
        const bool.fromEnvironment('SKOLARY_APPFOLDER_PROBE') ||
        !workspaceActive()) {
      throw StateError('Private web receive unavailable.');
    }
    final session = _requireBrowserSession();
    bool active() {
      final verified = session.verifiedUser;
      return workspaceActive() &&
          verified != null &&
          verified.id.toLowerCase() == expected.id.toLowerCase() &&
          verified.tenantId.toLowerCase() == expected.tenantId.toLowerCase();
    }

    if (!active()) throw StateError('Workspace closed.');
    final String token;
    try {
      token = await session.acquireAppFolderToken(
        expected,
        interactive: interactive,
      );
    } on BrowserAppFolderAuthorizationRequired {
      return const PrivateWebReceiveResult(
        PrivateWebReceiveStatus.authorizationRequired,
      );
    } on BrowserAppFolderFailure catch (failure) {
      return PrivateWebReceiveResult(
        PrivateWebReceiveStatus.blocked,
        diagnosticCode: failure.diagnosticCode,
      );
    } on MicrosoftSessionException {
      return const PrivateWebReceiveResult(
        PrivateWebReceiveStatus.blocked,
        diagnosticCode: 'A05',
      );
    }
    if (!active()) {
      return const PrivateWebReceiveResult(
        PrivateWebReceiveStatus.paused,
        diagnosticCode: 'A01',
      );
    }
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    final service = PrivateWebReceiveService(
      client: _client,
      respectRevisionFence: true,
      enableWrites:
          JStudiosAppVersion.permitsSyntheticWebWriter(
            expected.tenantId,
            expected.id,
          ) ||
          (Uri.base.origin == 'https://skolary-jstudios.pages.dev' &&
              Uri.base.path == '/private-preview/' &&
              active() &&
              JStudiosAppVersion.permitsStableWebWriter(
                expected.tenantId,
                expected.id,
              )),
    );
    var stage = 'W07';
    var result = const PrivateWebReceiveResult(PrivateWebReceiveStatus.blocked);
    try {
      repository = await JStudiosSchoolRepository.open(
        tenantId: expected.tenantId,
        userId: expected.id,
      );
      stage = 'W08';
      storage = await SqliteSyncStorage.openPrivate(repository.accountScope);
      stage = 'W02';
      result = await service.run(
        user: expected,
        repository: repository,
        storage: storage,
        tokenProvider: () async => token,
        sessionActive: active,
        mayImport: mayImport,
      );
    } catch (_) {
      result = PrivateWebReceiveResult(
        PrivateWebReceiveStatus.blocked,
        diagnosticCode: stage,
      );
    } finally {
      service.dispose();
      var closeFailed = false;
      try {
        await storage?.close();
      } catch (_) {
        closeFailed = true;
      }
      try {
        await repository?.close();
      } catch (_) {
        closeFailed = true;
      }
      if (closeFailed) {
        result = PrivateWebReceiveResult(
          PrivateWebReceiveStatus.blocked,
          imported: result.imported,
          diagnosticCode: 'W09',
        );
      }
    }
    return result;
  }

  Future<PrivateWebSyncInspection> inspectPrivateWebSync(
    MicrosoftUser expected, {
    required Future<JStudiosV080Snapshot> Function() readLocal,
    Future<void> Function(JStudiosV080Snapshot)? validateCloudSnapshot,
    Future<PrivateWebBaselineState> Function()? readBaseline,
    PrivateWebRecoveryReader? readPendingRecovery,
    Future<void> Function(List<int>)? persistInitialBaseline,
    required bool Function() workspaceActive,
  }) async {
    if (!kIsWeb ||
        !browserAuthProbe ||
        !JStudiosAppVersion.privateWebSyncInspection ||
        const bool.fromEnvironment('SKOLARY_APPFOLDER_PROBE') ||
        !workspaceActive()) {
      throw const MicrosoftSessionException(
        'OneDrive-Vorpruefung nicht freigegeben.',
      );
    }
    final session = _requireBrowserSession();
    bool active() {
      final verified = session.verifiedUser;
      return workspaceActive() &&
          verified != null &&
          verified.id.toLowerCase() == expected.id.toLowerCase() &&
          verified.tenantId.toLowerCase() == expected.tenantId.toLowerCase();
    }

    if (!active()) {
      throw const MicrosoftSessionException(
        'Browser-Sitzung nicht verfuegbar.',
      );
    }
    final token = await session.acquireAppFolderToken(
      expected,
      interactive: true,
    );
    final inspector = PrivateWebSyncInspector(
      client: _client,
      respectRevisionFence: true,
    );
    try {
      final result = await inspector.inspect(
        user: expected,
        token: token,
        readLocal: readLocal,
        sessionActive: active,
        readBaseline: JStudiosAppVersion.privateWebManualSyncReview
            ? readBaseline
            : null,
        readPendingRecovery: JStudiosAppVersion.privateWebManualSyncReview
            ? readPendingRecovery
            : null,
        validateRecovery: validateCloudSnapshot,
      );
      if (!JStudiosAppVersion.privateWebCloudBackup ||
          validateCloudSnapshot == null) {
        return result;
      }
      final backed = result.withCloudBackupExporter((ticket, password) async {
        if (!active()) {
          throw const MicrosoftSessionException(
            'Browser-Sitzung nicht verfuegbar.',
          );
        }
        final freshToken = await session.acquireAppFolderToken(expected);
        final exporter = PrivateWebSyncInspector(
          client: _client,
          respectRevisionFence: true,
        );
        try {
          return await exporter.exportEncryptedCloudBackup(
            user: expected,
            token: freshToken,
            ticket: ticket,
            password: password,
            sessionActive: active,
            validateSnapshot: validateCloudSnapshot,
          );
        } finally {
          exporter.dispose();
        }
      });
      if (!JStudiosAppVersion.privateWebManualSyncReview ||
          persistInitialBaseline == null) {
        return backed;
      }
      return backed.withInitialBaselineConfirmer((ticket) async {
        if (!active()) {
          throw const MicrosoftSessionException(
            'Browser-Sitzung nicht verfuegbar.',
          );
        }
        final freshToken = await session.acquireAppFolderToken(expected);
        final confirmer = PrivateWebSyncInspector(
          client: _client,
          respectRevisionFence: true,
        );
        try {
          await confirmer.confirmInitialBaseline(
            user: expected,
            token: freshToken,
            ticket: ticket,
            sessionActive: active,
            readLocal: readLocal,
            validateSnapshot: validateCloudSnapshot,
            persistInitial: persistInitialBaseline,
          );
        } finally {
          confirmer.dispose();
        }
      });
    } finally {
      inspector.dispose();
    }
  }

  Future<String> runBrowserTenantSafeSyncProbe(
    MicrosoftUser expected,
    String nonce,
    sqlite.DatabaseFactory factory,
  ) async {
    _requireAppFolderProbe();
    final session = _requireBrowserSession();
    Future<String> token() => session.acquireAppFolderToken(expected);
    return TenantSafeSyncProbe(
      client: _client,
      factory: factory,
    ).run(nonce: nonce, tokenProvider: token);
  }

  Future<String> runBrowserTenantWriterProbe(
    MicrosoftUser expected,
    String nonce,
    sqlite.DatabaseFactory factory,
  ) async {
    _requireAppFolderProbe();
    final session = _requireBrowserSession();
    bool active() {
      final verified = session.verifiedUser;
      return verified != null &&
          verified.id.toLowerCase() == expected.id.toLowerCase() &&
          verified.tenantId.toLowerCase() == expected.tenantId.toLowerCase();
    }

    return TenantSafeSyncProbe(
      client: _client,
      factory: factory,
    ).runBrowserWriter(
      nonce: nonce,
      tokenProvider: () => session.acquireAppFolderToken(expected),
      active: active,
    );
  }

  Future<String> runBrowserTenantRecoveryProbe(
    MicrosoftUser expected,
    String nonce,
    sqlite.DatabaseFactory factory,
  ) async {
    _requireAppFolderProbe();
    final session = _requireBrowserSession();
    Future<String> token() => session.acquireAppFolderToken(expected);
    return TenantSafeSyncProbe(
      client: _client,
      factory: factory,
    ).runRecovery(nonce: nonce, tokenProvider: token);
  }

  Future<String> runBrowserRevisionProbe(
    MicrosoftUser expected,
    String nonce,
    sqlite.DatabaseFactory factory,
  ) async {
    _requireAppFolderProbe();
    final session = _requireBrowserSession();
    bool active() {
      final verified = session.verifiedUser;
      return verified != null &&
          verified.id.toLowerCase() == expected.id.toLowerCase() &&
          verified.tenantId.toLowerCase() == expected.tenantId.toLowerCase();
    }

    if (!active()) throw StateError('Browser session ended.');
    final token = await session.acquireAppFolderToken(expected);
    if (!active()) throw StateError('Browser session ended.');
    return RevisionProbeScenario(
      client: _client,
      factory: factory,
    ).run(nonce: nonce, token: token, active: active);
  }

  /// The normal login path does not call this. A future explicit cutover
  /// action must supply the already sealed legacy owner and license gate.
  /// Browser credentials are silent-only; no surprise consent prompts.
  Future<RevisionOwnedSession> openRevisionWorkspace(
    MicrosoftUser expected, {
    required bool Function() workspaceActive,
    required bool Function() legacyQuiescent,
    required bool Function() cutoverAuthorized,
    required Future<bool> Function() pendingLegacyWrite,
    required String writer,
    bool allowInitialPublication = true,
  }) async {
    if (!RevisionAccountSyncPreview.enabled ||
        _revisionClosing ||
        _revisionDisposed ||
        _revisionOpening != null ||
        _revisionOwner != null ||
        expected.tenantId.toLowerCase() != tenantId.toLowerCase()) {
      throw const MicrosoftSessionException('Revision workspace unavailable.');
    }
    final generation = _revisionGeneration;
    bool active() =>
        !_revisionDisposed &&
        !_revisionClosing &&
        generation == _revisionGeneration &&
        workspaceActive() &&
        legacyQuiescent() &&
        cutoverAuthorized();
    if (!active()) {
      throw const MicrosoftSessionException('Revision workspace unavailable.');
    }
    Future<String> acquire() async {
      if (!active()) {
        throw const MicrosoftSessionException('Revision workspace closed.');
      }
      final token = kIsWeb
          ? await _requireBrowserSession().acquireAppFolderToken(expected)
          : await graphAccessTokenFor(expected);
      if (!active()) {
        throw const MicrosoftSessionException('Revision workspace closed.');
      }
      return token;
    }

    final opening = RevisionOwnedSession.open(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      authorizePreflight: kIsWeb
          ? () async {
              if (!active()) {
                throw const MicrosoftSessionException(
                  'Revision workspace closed.',
                );
              }
              await _requireBrowserSession().acquireAppFolderToken(
                expected,
                interactive: true,
              );
              if (!active()) {
                throw const MicrosoftSessionException(
                  'Revision workspace closed.',
                );
              }
            }
          : null,
      sessionActive: active,
      legacyQuiescent: legacyQuiescent,
      cutoverAuthorized: cutoverAuthorized,
      pendingLegacyWrite: pendingLegacyWrite,
      allowInitialPublication: allowInitialPublication,
      writer: writer,
    );
    _revisionOpening = opening;
    try {
      final owner = await opening;
      if (!active()) {
        await owner.close();
        throw const MicrosoftSessionException('Revision workspace closed.');
      }
      return _revisionOwner = owner;
    } finally {
      if (identical(_revisionOpening, opening)) _revisionOpening = null;
    }
  }

  Future<void> _closeRevisionWorkspace() async {
    _revisionGeneration++;
    final existing = _revisionOwner;
    _revisionOwner = null;
    existing?.revoke();
    final opening = _revisionOpening;
    try {
      if (opening != null) {
        try {
          final owner = await opening;
          await owner.close();
        } catch (_) {}
      }
    } finally {
      await existing?.close();
    }
  }

  /// Independent signature vault permission; no broader Graph scopes.
  Future<SignatureCloudTransport> openSignatureCloud(
    MicrosoftUser expected, {
    required bool interactive,
    required bool Function() active,
  }) async {
    bool allowed() =>
        active() &&
        JStudiosAppVersion.signatureCloudEnabled &&
        (!kIsWeb ||
            (JStudiosAppVersion.pilotWeb && browserIdentityMatches(expected)));
    if (!allowed()) {
      throw const MicrosoftSessionException('Signature cloud unavailable.');
    }
    if (kIsWeb && interactive) {
      await _requireBrowserSession().acquireAppFolderToken(
        expected,
        interactive: true,
      );
    }
    Future<String> acquire() async {
      if (!allowed()) {
        throw const MicrosoftSessionException('Signature session ended.');
      }
      final token = kIsWeb
          ? await _requireBrowserSession().acquireAppFolderToken(expected)
          : await graphAccessTokenFor(expected);
      if (!allowed()) {
        throw const MicrosoftSessionException('Signature session ended.');
      }
      return token;
    }

    await acquire();
    return SignatureVaultGraphTransport(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      active: allowed,
    );
  }

  /// Only the isolated diagnostic entrypoint may run this synthetic probe.
  /// Normal builds cannot use it, and it has no production signature path.
  Future<({bool staleRejected, bool raceRejected, bool cleaned})>
  runSignatureCasDiagnostic(
    MicrosoftUser expected, {
    required String nonce,
    required bool Function() active,
  }) async {
    if (!const bool.fromEnvironment('SKOLARY_SIGNATURE_CAS_DIAGNOSTIC') ||
        !active()) {
      throw const MicrosoftSessionException(
        'Signature diagnostic unavailable.',
      );
    }
    bool allowed() => active() && (!kIsWeb || browserIdentityMatches(expected));
    Future<String> acquire() async {
      if (!allowed()) {
        throw const MicrosoftSessionException('Signature diagnostic ended.');
      }
      final token = kIsWeb
          ? await _requireBrowserSession().acquireAppFolderToken(expected)
          : await graphAccessTokenFor(expected);
      if (!allowed()) {
        throw const MicrosoftSessionException('Signature diagnostic ended.');
      }
      return token;
    }

    final probe = SignatureV3GraphCapabilityProbe(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      active: allowed,
    );
    try {
      return await probe.run(nonce: nonce);
    } finally {
      probe.close();
    }
  }

  Future<({bool staleRejected, bool raceRejected, bool cleaned})>
  runProfileCasDiagnostic(
    MicrosoftUser expected, {
    required String nonce,
    required Uint8List syntheticPhoto,
    required bool Function() active,
  }) async {
    bool allowed() =>
        active() &&
        const bool.fromEnvironment('SKOLARY_PROFILE_CAS_DIAGNOSTIC') &&
        (!kIsWeb ||
            (Uri.base.origin == 'http://localhost:8765' &&
                browserIdentityMatches(expected)));
    if (!allowed()) {
      throw const MicrosoftSessionException('Profile diagnostic unavailable.');
    }
    Future<String> acquire() async {
      if (!allowed()) {
        throw const MicrosoftSessionException('Profile diagnostic ended.');
      }
      final token = kIsWeb
          ? await _requireBrowserSession().acquireAppFolderToken(expected)
          : await graphAccessTokenFor(expected);
      if (!allowed()) {
        throw const MicrosoftSessionException('Profile diagnostic ended.');
      }
      return token;
    }

    return ProfileGraphCapabilityProbe(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      active: allowed,
    ).run(nonce: nonce, syntheticPhoto: syntheticPhoto);
  }

  /// Profile cloud is an independent AppFolder file on the same admitted
  /// Microsoft session. The actual provider CAS gate must be explicitly
  /// enabled in a reviewed build; no new scopes and no interactive prompt.
  /// Local owner-only feature acceptance. The production workspace never
  /// uses this entry point. No other Graph file or account is exposed.
  Future<ProfileGraphTransport> openOwnerProfileWebTest(
    MicrosoftUser expected, {
    required bool Function() active,
  }) async {
    const owner = String.fromEnvironment('JSTUDIOS_ADMIN_OBJECT_ID');
    bool allowed() =>
        kIsWeb &&
        const bool.fromEnvironment('SKOLARY_PROFILE_WEB_OWNER_TEST') &&
        JStudiosAppVersion.profileGraphCasVerified &&
        JStudiosAppVersion.pilotWeb &&
        Uri.base.origin == 'http://localhost:8765' &&
        Uri.base.path == '/' &&
        !_revisionDisposed &&
        !_revisionClosing &&
        active() &&
        owner.isNotEmpty &&
        expected.id.toLowerCase() == owner.toLowerCase() &&
        expected.tenantId.toLowerCase() == tenantId.toLowerCase() &&
        browserIdentityMatches(expected);
    if (!allowed()) {
      throw const MicrosoftSessionException('Owner profile test unavailable.');
    }
    Future<String> acquire() async {
      if (!allowed()) throw StateError('Owner profile test ended');
      final token = await _requireBrowserSession().acquireAppFolderToken(
        expected,
      );
      if (!allowed()) throw StateError('Owner profile test ended');
      return token;
    }

    return ProfileGraphTransport(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      active: allowed,
      conditionalWritesVerified: true,
    );
  }

  Future<ProfileGraphTransport> openProfileCloud(
    MicrosoftUser expected, {
    required bool Function() active,
  }) async {
    bool allowed() =>
        active() &&
        JStudiosAppVersion.profileSyncEnabled &&
        JStudiosAppVersion.profileGraphCasVerified &&
        (!JStudiosAppVersion.profileOwnerOnly ||
            (!kIsWeb &&
                expected.id.toLowerCase() ==
                    const String.fromEnvironment('JSTUDIOS_ADMIN_OBJECT_ID')
                        .toLowerCase() &&
                expected.tenantId.toLowerCase() == tenantId)) &&
        !_revisionDisposed &&
        !_revisionClosing &&
        !JStudiosAppVersion.nativePilotInspection &&
        (!JStudiosAppVersion.profileOwnerWebAppTest ||
            (kIsWeb &&
                JStudiosAppVersion.permitsOwnerProfileWebApp(
                  Uri.base,
                  expected.tenantId,
                  expected.id,
                ))) &&
        (!kIsWeb ||
            (browserIdentityMatches(expected) &&
                (JStudiosAppVersion.permitsOwnerProfileWebApp(
                      Uri.base,
                      expected.tenantId,
                      expected.id,
                    ) ||
                    (Uri.base.origin == 'https://skolary-jstudios.pages.dev' &&
                        Uri.base.path == '/private-preview/' &&
                        JStudiosAppVersion.permitsStableWebWriter(
                          expected.tenantId,
                          expected.id,
                        )) ||
                    JStudiosAppVersion.permitsSyntheticWebWriter(
                      expected.tenantId,
                      expected.id,
                    ))));
    if (!allowed()) {
      throw const MicrosoftSessionException('Profile cloud unavailable.');
    }
    Future<String> acquire() async {
      if (!allowed()) {
        throw const MicrosoftSessionException('Profile session ended.');
      }
      final token = kIsWeb
          ? await _requireBrowserSession().acquireAppFolderToken(expected)
          : await graphAccessTokenFor(expected);
      if (!allowed()) {
        throw const MicrosoftSessionException('Profile session ended.');
      }
      return token;
    }

    return ProfileGraphTransport(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      active: allowed,
      conditionalWritesVerified: JStudiosAppVersion.profileGraphCasVerified,
    );
  }

  Future<OwnerAnalyticsArchiveGraph> openOwnerAnalyticsArchive(
    MicrosoftUser expected, {
    required bool Function() active,
  }) async {
    bool allowed() =>
        active() &&
        !kIsWeb &&
        const bool.fromEnvironment('SKOLARY_OWNER_ANALYTICS_PANEL') &&
        expected.id.toLowerCase() ==
            const String.fromEnvironment('JSTUDIOS_ADMIN_OBJECT_ID')
                .toLowerCase() &&
        expected.tenantId.toLowerCase() == tenantId &&
        JStudiosAppVersion.profileGraphCasVerified &&
        !_revisionDisposed &&
        !_revisionClosing &&
        !JStudiosAppVersion.nativePilotInspection;
    if (!allowed()) {
      throw const MicrosoftSessionException('Owner archive unavailable');
    }
    return OwnerAnalyticsArchiveGraph(
      identity: expected,
      client: _client,
      active: allowed,
      tokenProvider: () async {
        if (!allowed()) {
          throw const MicrosoftSessionException('Owner archive session ended');
        }
        final token = await graphAccessTokenFor(expected);
        if (!allowed()) {
          throw const MicrosoftSessionException('Owner archive session ended');
        }
        return token;
      },
    );
  }

  /// Automatic signature sync reuses the established account-scoped Graph
  /// session. No additional password or interactive token request.
  Future<SignatureV3Transport> openSignatureV3Cloud(
    MicrosoftUser expected, {
    required bool Function() active,
  }) async {
    bool allowed() =>
        active() &&
        JStudiosAppVersion.signatureV3Enabled &&
        (!kIsWeb ||
            (JStudiosAppVersion.pilotWeb && browserIdentityMatches(expected)));
    if (!allowed()) {
      throw const MicrosoftSessionException('Signature cloud unavailable.');
    }
    Future<String> acquire() async {
      if (!allowed()) {
        throw const MicrosoftSessionException('Signature session ended.');
      }
      final token = kIsWeb
          ? await _requireBrowserSession().acquireAppFolderToken(expected)
          : await graphAccessTokenFor(expected);
      if (!allowed()) {
        throw const MicrosoftSessionException('Signature session ended.');
      }
      return token;
    }

    await acquire();
    return SignatureV3GraphTransport(
      identity: expected,
      client: _client,
      tokenProvider: acquire,
      active: allowed,
      conditionalWritesVerified: true,
    );
  }

  /// Resolve one exact directory account on an explicitly opened native owner
  /// screen. Ordinary student login and synchronization scopes stay unchanged.
  /// This operation is read-only and never returns or persists a Graph token.
  Future<PilotDirectoryAccount> lookupPilotDirectoryAccount(
    MicrosoftUser owner,
    String address, {
    required bool Function() active,
  }) async {
    const configuredOwner = String.fromEnvironment('JSTUDIOS_ADMIN_OBJECT_ID');
    const tester = bool.fromEnvironment('SKOLARY_TESTER_BUILD');
    bool allowed() =>
        !kIsWeb &&
        !tester &&
        !_revisionDisposed &&
        !_revisionClosing &&
        active() &&
        PilotDirectoryLookup.validObjectId(configuredOwner.toLowerCase()) &&
        owner.id.toLowerCase() == configuredOwner.toLowerCase() &&
        owner.tenantId.toLowerCase() == tenantId;
    void requireActive() {
      if (!allowed()) {
        throw const PilotDirectoryException(
          PilotDirectoryFailure.inactiveOwner,
        );
      }
    }

    requireActive();
    final target = PilotDirectoryLookup.normalizeUpn(address);
    final stored = await _sessionStore.read();
    requireActive();
    if (stored == null) {
      throw const PilotDirectoryException(PilotDirectoryFailure.inactiveOwner);
    }
    late final CachedMicrosoftSession session;
    try {
      session = CachedMicrosoftSession.fromJson(_readObject(stored));
    } catch (_) {
      throw const PilotDirectoryException(PilotDirectoryFailure.inactiveOwner);
    }
    if (session.tenantId.toLowerCase() != tenantId ||
        session.userId.toLowerCase() != owner.id.toLowerCase()) {
      throw const PilotDirectoryException(PilotDirectoryFailure.inactiveOwner);
    }
    final transport = http.Request('POST', _tokenEndpoint)
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers['Accept'] = 'application/json'
      ..bodyFields = {
        'client_id': clientId,
        'grant_type': 'refresh_token',
        'refresh_token': session.refreshToken,
        'scope': 'https://graph.microsoft.com/User.Read https://graph.microsoft.com/User.ReadBasic.All',
      };
    final Map<String, dynamic> data;
    try {
      final response = await _client
          .send(transport)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        try {
          await response.stream
              .listen((_) {})
              .cancel()
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
        if ([400, 401, 403].contains(response.statusCode)) {
          throw const PilotDirectoryException(
            PilotDirectoryFailure.permissionUnavailable,
          );
        }
        throw const PilotDirectoryException(PilotDirectoryFailure.unavailable);
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 15),
      )) {
        if (bytes.length + chunk.length > 128 * 1024) {
          throw const PilotDirectoryException(
            PilotDirectoryFailure.unavailable,
          );
        }
        bytes.addAll(chunk);
      }
      data = _readObject(utf8.decode(bytes));
    } on PilotDirectoryException {
      rethrow;
    } catch (_) {
      throw const PilotDirectoryException(PilotDirectoryFailure.unavailable);
    }
    requireActive();
    if (await _sessionStore.read() != stored) {
      throw const PilotDirectoryException(PilotDirectoryFailure.inactiveOwner);
    }
    final token = data['access_token'];
    final scope = data['scope'];
    if (token is! String ||
        token.isEmpty ||
        token.length > 16384 ||
        scope is! String ||
        !scope
            .split(' ')
            .any(
              (s) =>
                  s == 'User.ReadBasic.All' ||
                  s == 'https://graph.microsoft.com/User.ReadBasic.All',
            )) {
      throw const PilotDirectoryException(
        PilotDirectoryFailure.permissionUnavailable,
      );
    }
    final result = await PilotDirectoryLookup(
      client: _client,
      tenantId: tenantId,
      ownerObjectId: configuredOwner.toLowerCase(),
      isActive: allowed,
    ).resolveExact(owner: owner, graphToken: token, address: target);
    requireActive();
    if (await _sessionStore.read() != stored) {
      throw const PilotDirectoryException(PilotDirectoryFailure.inactiveOwner);
    }
    requireActive();
    // A one-shot directory query deliberately does not replace the primary
    // session: a concurrent Graph sync may already have rotated that token.
    // Microsoft refresh tokens are not revoked merely by this exchange.
    return result;
  }

  /// Acquire a dedicated Skolary API token, not a Graph token or ID token.
  Future<String> admissionAccessTokenFor(MicrosoftUser expected) async {
    const apiId = String.fromEnvironment('SKOLARY_ADMISSION_API_ID');
    if (!RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(apiId) ||
        expected.tenantId.toLowerCase() != tenantId) {
      throw const MicrosoftSessionException('Admission API unavailable.');
    }
    final scope = 'api://$apiId/Pilot.Access';
    if (kIsWeb) {
      return _requireBrowserSession().acquireAdmissionToken(expected, scope);
    }
    return _withNativeSessionLock(
      () => _nativeAdmissionAccessTokenFor(expected, scope),
    );
  }

  Future<String> _nativeAdmissionAccessTokenFor(
    MicrosoftUser expected,
    String scope,
  ) async {
    final stored = await _sessionStore.read();
    if (stored == null) {
      throw const MicrosoftSessionException('Admission session unavailable.');
    }
    final session = CachedMicrosoftSession.fromJson(_readObject(stored));
    if (session.tenantId.toLowerCase() != expected.tenantId.toLowerCase() ||
        session.userId.toLowerCase() != expected.id.toLowerCase()) {
      throw const MicrosoftSessionException('Admission account mismatch.');
    }
    final response = await _client
        .post(
          _tokenEndpoint,
          body: {
            'client_id': clientId,
            'grant_type': 'refresh_token',
            'refresh_token': session.refreshToken,
            'scope': scope,
          },
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw const MicrosoftSessionException(
        'Admission permission unavailable.',
      );
    }
    final data = _readObject(response.body);
    final token = data['access_token'];
    if (token is! String ||
        token.isEmpty ||
        token.length > 16384 ||
        await _sessionStore.read() != stored) {
      throw const MicrosoftSessionException('Admission session changed.');
    }
    // Preserve the existing verified account and refresh-token rotation.
    final rotated = data['refresh_token'];
    if (rotated is String && rotated.isNotEmpty) {
      await _saveSession(user: expected, refreshToken: rotated);
    }
    return token;
  }

  Future<String> graphAccessTokenFor(MicrosoftUser expected) async {
    if (kIsWeb) {
      throw const MicrosoftSessionException(
        'OneDrive-Synchronisation im Browser noch nicht freigegeben.',
      );
    }
    return _withNativeSessionLock(() => _nativeGraphAccessTokenFor(expected));
  }

  Future<String> _nativeGraphAccessTokenFor(MicrosoftUser expected) async {
    final stored = await _sessionStore.read();
    if (stored == null || stored.isEmpty) {
      throw const MicrosoftSessionException(
        'Keine gespeicherte Sitzung. Bitte erneut mit Microsoft 365 anmelden.',
      );
    }
    late final CachedMicrosoftSession session;
    try {
      session = CachedMicrosoftSession.fromJson(_readObject(stored));
    } catch (_) {
      throw const MicrosoftSessionException('Ungültige Microsoft-Sitzung.');
    }
    if (session.tenantId.toLowerCase() != expected.tenantId.toLowerCase() ||
        session.userId.toLowerCase() != expected.id.toLowerCase()) {
      throw const MicrosoftSessionException(
        'Microsoft-Konto stimmt nicht überein.',
      );
    }
    final digest = sha256.convert(utf8.encode(session.refreshToken)).toString();
    final cached = _graphToken;
    final expires = _graphExpiresAt;
    if (cached != null &&
        expires != null &&
        _graphSessionDigest == digest &&
        DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 2))
            .isBefore(expires)) {
      return cached;
    }
    invalidateGraphToken();
    final requestedAt = DateTime.now().toUtc();
    final response = await _client
        .post(
          _tokenEndpoint,
          body: {
            'client_id': clientId,
            'grant_type': 'refresh_token',
            'refresh_token': session.refreshToken,
            'scope': scopes,
          },
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw MicrosoftSessionException(
        'Microsoft-Token konnte nicht erneuert werden '
        '(HTTP ${response.statusCode}). Bitte neu anmelden.',
      );
    }
    final data = _readObject(response.body);
    final access = data['access_token'];
    if (access is! String || access.isEmpty) {
      throw const MicrosoftSessionException('Microsoft-Zugriffstoken fehlt.');
    }
    final verified = await _readMicrosoftUser(access);
    if (verified.id.toLowerCase() != expected.id.toLowerCase() ||
        verified.tenantId.toLowerCase() != expected.tenantId.toLowerCase()) {
      throw const MicrosoftSessionException(
        'Graph bestätigt ein anderes Konto.',
      );
    }
    final rotated = data['refresh_token'];
    final refresh = rotated is String && rotated.isNotEmpty
        ? rotated
        : session.refreshToken;
    if (await _sessionStore.read() != stored) {
      throw const MicrosoftSessionException('Graph session changed.');
    }
    await _saveSession(user: verified, refreshToken: refresh);
    final expiresIn = int.tryParse('${data['expires_in']}');
    if (expiresIn != null && expiresIn > 120) {
      _graphToken = access;
      _graphSessionDigest = sha256.convert(utf8.encode(refresh)).toString();
      _graphExpiresAt = requestedAt.add(Duration(seconds: expiresIn));
    }
    return access;
  }

  // Loescht nur die lokale Microsoft-Sitzung.
  // Der private Admin-Schluessel bleibt unberuehrt.
  Future<void> signOut() async {
    _revisionClosing = true;
    try {
      await _closeRevisionWorkspace();
      if (kIsWeb) {
        await _browserSession?.signOut();
        return;
      }
      await _withNativeSessionLock(() async {
        invalidateGraphToken();
        await _sessionStore.clear();
        _sessionSaved = false;
      });
    } finally {
      _revisionClosing = false;
    }
  }

  void dispose() {
    _revisionDisposed = true;
    _revisionOwner?.revoke();
    invalidateGraphToken();
    if (_revisionOwner == null && _revisionOpening == null) {
      _client.close();
      return;
    }
    unawaited(
      _closeRevisionWorkspace()
          .whenComplete(() {
            invalidateGraphToken();
            _client.close();
          })
          .catchError((Object _) {}),
    );
  }
}
