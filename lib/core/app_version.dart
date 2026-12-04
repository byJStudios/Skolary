/// Central release metadata. Verified against pubspec by the release test.
abstract final class JStudiosAppVersion {
  static const name = '0.9.0';
  static const build = '63';
  static const candidate = 'Public Beta';
  static const compactCandidate = 'Beta';
  static const developerBadge = bool.fromEnvironment('SKOLARY_DEVELOPER_BADGE');
  static const signatureCloudEnabled = bool.fromEnvironment(
    'SKOLARY_SIGNATURE_CLOUD_ENABLED',
  );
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
  static const badge = nativePilotInspection
      ? 'v$name b$build Pilot (local only)'
      : pilotWeb
      ? 'v$name Web $candidate'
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
      : 'v$name b$build';
  static const release = nativePilotInspection
      ? 'Version $name $candidate b$build (sync disabled for inspection)'
      : pilotWeb
      ? (bool.fromEnvironment('SKOLARY_REVISION_OPT_IN')
            ? 'v$name Web $candidate (owner revision opt-in)'
            : 'v$name Web $candidate (receive only)')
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
      : 'Version $name $candidate b$build';
}
