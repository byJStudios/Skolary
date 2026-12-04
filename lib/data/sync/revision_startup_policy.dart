import '../storage/sqlite_sync_storage.dart';

enum RevisionStartupRoute { legacy, localOnly, revisionPreview }

/// Build authorization is a deployment gate, not a substitute for Microsoft
/// authentication and the existing signed-license decision. The first
/// account preview supports native joining only after a local opt-in. Unknown storage disables legacy.
abstract final class RevisionStartupPolicy {
  static const requested = bool.fromEnvironment(
    'SKOLARY_REVISION_ACCOUNT_PREVIEW',
  );
  static const optInRequired = bool.fromEnvironment('SKOLARY_REVISION_OPT_IN');
  static const nativeSupported = bool.fromEnvironment(
    'SKOLARY_REVISION_NATIVE_PREVIEW',
  );

  static bool permits({
    required bool previewRequested,
    required bool writePreviewEnabled,
    required bool supportedPlatform,
    required String accountScope,
    required String authorizedScope,
  }) =>
      previewRequested &&
      writePreviewEnabled &&
      supportedPlatform &&
      RegExp(r'^school_[a-f0-9]{64}\.sqlite$').hasMatch(accountScope) &&
      accountScope == authorizedScope;

  static const approvedScope = String.fromEnvironment(
    'SKOLARY_REVISION_APPROVED_SCOPE',
  );

  static RevisionStartupRoute choose({
    required bool previewRequested,
    required bool writePreviewEnabled,
    required bool supportedPlatform,
    required String accountScope,
    required String authorizedScope,
    required RevisionStartupStorage storage,
    bool localInspectionOnly = false,
    bool requireLocalIntent = false,
  }) {
    if (localInspectionOnly || storage == RevisionStartupStorage.unavailable) {
      return RevisionStartupRoute.localOnly;
    }
    if (requireLocalIntent && storage == RevisionStartupStorage.unselected) {
      return RevisionStartupRoute.legacy;
    }
    if (previewRequested) {
      return permits(
            previewRequested: previewRequested,
            writePreviewEnabled: writePreviewEnabled,
            supportedPlatform: supportedPlatform,
            accountScope: accountScope,
            authorizedScope: authorizedScope,
          )
          ? RevisionStartupRoute.revisionPreview
          : RevisionStartupRoute.localOnly;
    }
    return storage == RevisionStartupStorage.locked
        ? RevisionStartupRoute.localOnly
        : RevisionStartupRoute.legacy;
  }
}
