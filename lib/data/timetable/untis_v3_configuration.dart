/// Public, nonsecret configuration for the official Untis Platform v3
/// integration. This is a preparatory contract, not an OAuth client.
/// Runtime discovery, token verification, consent and school activation
/// must succeed before any timetable requests are authorized.
enum UntisEnvironment {
  integration('api.integration.webuntis.dev'),
  production('api.webuntis.com');

  const UntisEnvironment(this.host);
  final String host;
}

class UntisV3Configuration {
  UntisV3Configuration({
    required this.environment,
    required this.tenantId,
    required this.clientId,
    required this.redirectUri,
    required Set<String> approvedScopes,
  }) : approvedScopes = Set.unmodifiable(approvedScopes) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(tenantId) ||
        clientId.isEmpty ||
        clientId.length > 256 ||
        RegExp(r'[\s\x00-\x1f]').hasMatch(clientId)) {
      throw ArgumentError('Invalid registered Untis identity.');
    }
    if (redirectUri.scheme != 'https' ||
        redirectUri.host.isEmpty ||
        !redirectUri.host.contains('.') ||
        redirectUri.host == 'localhost' ||
        redirectUri.host.endsWith('.localhost') ||
        redirectUri.host == '127.0.0.1' ||
        redirectUri.host == '0.0.0.0' ||
        redirectUri.userInfo.isNotEmpty ||
        redirectUri.hasQuery ||
        redirectUri.hasFragment ||
        redirectUri.port != 443 ||
        redirectUri.path.isEmpty ||
        redirectUri.path == '/') {
      throw ArgumentError('Registered HTTPS callback required.');
    }
    if (!this.approvedScopes.contains('openid') ||
        this.approvedScopes.contains('untis-profile') ||
        this.approvedScopes.any(
          (scope) =>
              !RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(scope) ||
              (scope != 'openid' && !scope.endsWith('.readonly')),
        )) {
      throw ArgumentError('Explicit read-only permissions required.');
    }
  }

  final UntisEnvironment environment;
  final String tenantId, clientId;
  final Uri redirectUri;
  final Set<String> approvedScopes;

  String get _ssoPath => '/WebUntis/api/sso/v3/$tenantId';
  Uri _endpoint(String path) => Uri.https(environment.host, path);
  Uri get discoveryUri =>
      _endpoint('$_ssoPath/.well-known/openid-configuration');
  Uri get timetableUri => _endpoint('/WebUntis/api/rest/extern/v3/timetable');
  Uri get deletedPeriodsUri =>
      _endpoint('/WebUntis/api/rest/extern/v3/timetable/deleted-periods');
  Uri get periodUri =>
      _endpoint('/WebUntis/api/rest/extern/v3/timetable/period');

  /// Conservative endpoint pinning for the documented central gateway.
  /// If the approved sandbox returns a different layout, review the
  /// contract rather than following an arbitrary identity endpoint.
  void verifyDiscovery(Map<String, Object?> metadata) {
    if (metadata['authorization_endpoint'] !=
            _endpoint('$_ssoPath/authorize').toString() ||
        metadata['token_endpoint'] != _endpoint('$_ssoPath/token').toString() ||
        metadata['issuer'] != _endpoint(_ssoPath).toString()) {
      throw const FormatException('Unexpected Untis discovery endpoints.');
    }
    final methods = metadata['code_challenge_methods_supported'];
    if (methods is! List || !methods.contains('S256')) {
      throw const FormatException('PKCE S256 not supported.');
    }
    final jwks = metadata['jwks_uri'];
    if (jwks is! String) throw const FormatException('Missing JWKS URI.');
    final uri = Uri.tryParse(jwks);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != environment.host ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        !uri.path.startsWith('$_ssoPath/')) {
      throw const FormatException('Unexpected Untis signing key endpoint.');
    }
  }
}
