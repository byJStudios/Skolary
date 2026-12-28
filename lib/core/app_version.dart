/// Central release metadata. Verified against pubspec by the release test.
abstract final class JStudiosAppVersion {
  static const name = '1.1.1';
  static const build = '106';
  static const candidate = 'Stable';
  static const compactCandidate = 'Stable';
  static const developerBadge = bool.fromEnvironment('SKOLARY_DEVELOPER_BADGE');
  static const profileOwnerOnly = bool.fromEnvironment(
    'SKOLARY_PROFILE_OWNER_ONLY',
  );
  // Private, loopback-only full PWA acceptance. Never a production writer.
  static const profileOwnerWebAppTest = bool.fromEnvironment(
    'SKOLARY_PROFILE_OWNER_WEB_APP_TEST',
  );
  static bool permitsOwnerProfileWebApp(
    Uri uri,
    String tenantId,
    String userId,
  ) {
    const owner = String.fromEnvironment('SKOLARY_PROFILE_WEB_OWNER_ID');
    const tenant = String.fromEnvironment('SKOLARY_MS_TENANT_ID');
    return profileOwnerWebAppTest &&
        profileSyncEnabled &&
        profileGraphCasVerified &&
        pilotWeb &&
        privateWebSilentReceive &&
        !stableWebRelease &&
        !privateWebWriterCompilePreview &&
        !signatureCloudEnabled &&
        !revisionAccountPreview &&
        !nativePilotInspection &&
        uri.origin == 'http://localhost:8765' &&
        uri.path == '/private-preview/' &&
        _directoryId.hasMatch(owner) &&
        _directoryId.hasMatch(tenant) &&
        owner != '00000000-0000-0000-0000-000000000000' &&
        tenant != '00000000-0000-0000-0000-000000000000' &&
        userId.toLowerCase() == owner.toLowerCase() &&
        tenantId.toLowerCase() == tenant.toLowerCase();
  }

  static const profileSyncEnabled = bool.fromEnvironment(
    'SKOLARY_PROFILE_SYNC_ENABLED',
  );
  static const profileGraphCasVerified = bool.fromEnvironment(
    'SKOLARY_PROFILE_GRAPH_CAS_VERIFIED',
  );
  static const signatureCloudEnabled = bool.fromEnvironment(
    'SKOLARY_SIGNATURE_CLOUD_ENABLED',
  );
  static const stableWebRelease =
      pilotWeb &&
      bool.fromEnvironment('SKOLARY_STABLE_BRANDING') &&
      bool.fromEnvironment('SKOLARY_LEGAL_GATE_REQUIRED') &&
      bool.fromEnvironment('SKOLARY_ADMISSION_DIRECTORY_ENABLED') &&
      bool.fromEnvironment('SKOLARY_STABLE_WEB_RELEASE') &&
      !bool.fromEnvironment('SKOLARY_WEB_WRITER_COMPILE_PREVIEW') &&
      !nativePilotInspection &&
      !revisionAccountPreview;
  static const parallelSignaturePortalPreview =
      pilotWeb &&
      signatureV3Enabled &&
      (stableWebRelease ||
          bool.fromEnvironment('SKOLARY_PARALLEL_SIGNATURE_PORTAL_PREVIEW'));
  static const signatureV3Enabled =
      signatureCloudEnabled &&
      bool.fromEnvironment('SKOLARY_SIGNATURE_V3_ENABLED') &&
      bool.fromEnvironment('SKOLARY_SIGNATURE_V3_GRAPH_CAS_VERIFIED');
  static const packageVersion = '$name+$build';
  static const privateWebPreview = bool.fromEnvironment(
    'SKOLARY_PRIVATE_WEB_PREVIEW',
  );
  static const privateWebSyncInspection =
      privateWebPreview && bool.fromEnvironment('SKOLARY_WEB_SYNC_INSPECTION');
  static const privateWebCloudBackup =
      privateWebSyncInspection &&
      bool.fromEnvironment('SKOLARY_WEB_CLOUD_BACKUP');
  static const privateWebManualSyncReview =
      privateWebCloudBackup &&
      bool.fromEnvironment('SKOLARY_WEB_MANUAL_SYNC_REVIEW');
  static const privateWebAutoReceive =
      privateWebManualSyncReview &&
      bool.fromEnvironment('SKOLARY_WEB_AUTO_RECEIVE');
  static const privateWebSilentReceive =
      privateWebAutoReceive &&
      bool.fromEnvironment('SKOLARY_WEB_SILENT_RECEIVE');
  // Compile-only integration lane. No real Microsoft account qualifies.
  // Production activation is a separate, reviewed change.
  static const privateWebWriterCompilePreview =
      pilotWeb &&
      privateWebSilentReceive &&
      !revisionAccountPreview &&
      !nativePilotInspection &&
      !stableWebRelease &&
      bool.fromEnvironment('SKOLARY_WEB_WRITER_COMPILE_PREVIEW');

  static final _directoryId = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  // The caller must additionally prove an active, verified Microsoft session.
  // Never grant the real-account writer to compile-only synthetic fixtures.
  static bool permitsStableWebWriter(String tenantId, String userId) =>
      stableWebRelease &&
      privateWebSilentReceive &&
      !const bool.fromEnvironment('SKOLARY_WEB_WRITER_COMPILE_PREVIEW') &&
      _directoryId.hasMatch(tenantId) &&
      _directoryId.hasMatch(userId) &&
      tenantId != '00000000-0000-0000-0000-000000000000' &&
      userId != '00000000-0000-0000-0000-000000000000';

  static bool permitsSyntheticWebWriter(String tenantId, String userId) =>
      privateWebWriterCompilePreview &&
      tenantId == 'synthetic-tenant-probe' &&
      userId == 'synthetic-app-integration';
  static const revisionAccountPreview =
      privateWebPreview &&
      bool.fromEnvironment('SKOLARY_REVISION_ACCOUNT_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_STORAGE_PREVIEW') &&
      bool.fromEnvironment('SKOLARY_REVISION_WRITE_PREVIEW');
  static const pilotWeb =
      privateWebPreview && bool.fromEnvironment('SKOLARY_PILOT_WEB');
  static const nativePilotInspection = bool.fromEnvironment(
    'SKOLARY_NATIVE_PILOT_INSPECTION',
  );
  static const publicLabel = 'v$name $candidate';
  static const badge = nativePilotInspection
      ? 'v$name b$build Pilot (local only)'
      : pilotWeb
      ? (stableWebRelease ? publicLabel : 'v$name Web Pilot')
      : revisionAccountPreview
      ? 'v0.8.2 Web Alpha 10 Revision Preview'
      : privateWebSilentReceive
      ? 'v0.8.2 Web Alpha 9 Preview'
      : privateWebAutoReceive
      ? 'v0.8.2 Web Alpha 8 Preview'
      : privateWebManualSyncReview
      ? 'v0.8.2 Web Alpha 7 Preview'
      : privateWebCloudBackup
      ? 'v0.8.2 Web Alpha 6 Preview'
      : privateWebSyncInspection
      ? 'v0.8.2 Web Alpha 5 Preview'
      : privateWebPreview
      ? 'v0.8.2 Web Alpha 3'
      : publicLabel;
  static const release = nativePilotInspection
      ? 'Version $name $candidate b$build (sync disabled for inspection)'
      : pilotWeb
      ? (stableWebRelease ? publicLabel : 'v$name Web Pilot')
      : revisionAccountPreview
      ? 'v0.8.2 Private Web Alpha 10 Revision Preview'
      : privateWebSilentReceive
      ? 'v0.8.2 Private Web Alpha 9 Preview'
      : privateWebAutoReceive
      ? 'v0.8.2 Private Web Alpha 8 Preview'
      : privateWebManualSyncReview
      ? 'v0.8.2 Private Web Alpha 7 Preview'
      : privateWebCloudBackup
      ? 'v0.8.2 Private Web Alpha 6 Preview'
      : privateWebSyncInspection
      ? 'v0.8.2 Private Web Alpha 5 Preview'
      : privateWebPreview
      ? 'v0.8.2 Private Web Alpha 3'
      : publicLabel;
}
