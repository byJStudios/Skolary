import 'oobe_local_evidence_unsupported.dart'
    if (dart.library.io) 'oobe_local_evidence_native.dart'
    as platform;

/// True only for positive native absence evidence. Unknown/unsupported
/// storage is not a new account. No actual school record reads.
Future<bool> hasNoExistingOobeFiles({
  required String schoolFileName,
  required String profileFileName,
}) => platform.hasNoExistingOobeFiles(
  schoolFileName: schoolFileName,
  profileFileName: profileFileName,
);
