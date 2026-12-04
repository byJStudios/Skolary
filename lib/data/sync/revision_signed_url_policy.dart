/// Conservative destination allowlist for preauthenticated Microsoft file
/// URLs. This is not a tenant authorization mechanism: the Graph account,
/// root, item metadata, immutable bytes and session are verified separately.
/// Unknown endpoints fail closed; never allow arbitrary Azure hosting or
/// fall back to forwarding the bearer to a download/upload host.
abstract final class RevisionSignedUrlPolicy {
  static Uri parse(Object? raw) {
    // Inspect the raw authority before Uri normalizes empty userinfo.
    final uri =
        raw is String &&
            raw.length <= 16384 &&
            RegExp(r'^https://[A-Za-z0-9.-]+(?::443)?/').hasMatch(raw) &&
            !RegExp(r'[\x00-\x20\x7f]').hasMatch(raw)
        ? Uri.tryParse(raw)
        : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        uri.hasFragment ||
        uri.port != 443 ||
        uri.path.isEmpty ||
        !RegExp(r'^[a-z0-9-]+(?:[.][a-z0-9-]+)+$').hasMatch(uri.host) ||
        !_allowed(uri.host)) {
      throw const FormatException('Unapproved signed file endpoint.');
    }
    return uri;
  }

  static bool _allowed(String host) =>
      host.endsWith('.sharepoint.com') ||
      host.endsWith('.files.1drv.com') ||
      host.endsWith('.up.1drv.com') ||
      host == 'onedrive.live.com' ||
      host == 'storage.live.com';
}
