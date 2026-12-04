import 'package:http/http.dart' as http;

import '../../core/microsoft_user.dart';
import '../school_repository.dart';
import '../storage/sqlite_sync_storage.dart';
import 'revision_probe_transport.dart';
import 'revision_sync_session_controller.dart';

/// Explicit owner of one revision workspace. Resources are opened only after
/// the authenticated shell has sealed its legacy coordinator and obtained
/// explicit cutover authorization. No automatic registration or fallback.
class RevisionOwnedSession {
  RevisionOwnedSession._(this.center, this._repository, this._storage);
  final RevisionSyncSessionController center;
  final JStudiosSchoolRepository _repository;
  final SqliteSyncStorage _storage;
  Future<void>? _closing;

  static Future<RevisionOwnedSession> open({
    required MicrosoftUser identity,
    required http.Client client,
    required Future<String> Function() tokenProvider,
    required bool Function() sessionActive,
    required bool Function() legacyQuiescent,
    required bool Function() cutoverAuthorized,
    required Future<bool> Function() pendingLegacyWrite,
    required String writer,
    bool allowInitialPublication = true,
    Future<void> Function()? authorizePreflight,
    Future<JStudiosSchoolRepository> Function()? openRepository,
    Future<SqliteSyncStorage> Function(String, bool Function())? openStorage,
  }) async {
    bool active() =>
        sessionActive() && legacyQuiescent() && cutoverAuthorized();
    void requireActive() {
      if (!RevisionAccountSyncPreview.enabled || !active()) {
        throw StateError('Revision workspace is not authorized.');
      }
    }

    requireActive();
    JStudiosSchoolRepository? repository;
    SqliteSyncStorage? storage;
    RevisionAccountSyncPreview? preview;
    RevisionSyncSessionController? center;
    try {
      repository =
          await (openRepository?.call() ??
              JStudiosSchoolRepository.open(
                tenantId: identity.tenantId,
                userId: identity.id,
              ));
      requireActive();
      final name = JStudiosSchoolRepository.scopedFileName(
        identity.tenantId,
        identity.id,
      );
      if (repository.accountScope != name) {
        throw StateError('Foreign repository.');
      }
      storage =
          await (openStorage?.call(name, active) ??
              SqliteSyncStorage.openAccountRevision(
                schoolFileName: name,
                active: active,
              ));
      requireActive();
      await storage.recordCutoverIntent(storage.scope);
      requireActive();
      preview = RevisionAccountSyncPreview(
        identity: identity,
        client: client,
        tokenProvider: tokenProvider,
        sessionActive: sessionActive,
        legacyQuiescent: legacyQuiescent,
        cutoverAuthorized: cutoverAuthorized,
        repository: repository,
        storage: storage,
        pendingLegacyWrite: pendingLegacyWrite,
        allowInitialPublication: allowInitialPublication,
      );
      center = RevisionSyncSessionController(
        session: preview,
        writer: writer,
        authorizePreflight: authorizePreflight,
      );
      requireActive();
      return RevisionOwnedSession._(center, repository, storage);
    } catch (_) {
      try {
        await preview?.revokeAndDrain();
        center?.dispose();
      } finally {
        try {
          await storage?.close();
        } finally {
          await repository?.close();
        }
      }
      rethrow;
    }
  }

  /// Immediate gate revocation, with cleanup after all in-flight operations.
  void revoke() => center.revoke();
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    revoke();
    try {
      await center.session.revokeAndDrain();
    } finally {
      center.dispose();
      try {
        await _storage.close();
      } finally {
        await _repository.close();
      }
    }
  }
}
