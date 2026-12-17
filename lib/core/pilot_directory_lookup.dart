import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'microsoft_user.dart';

/// Result of an exact, delegated Microsoft directory lookup.
/// This is not a grant or an authorization decision.
class PilotDirectoryAccount {
  const PilotDirectoryAccount({
    required this.tenantId,
    required this.objectId,
    required this.userPrincipalName,
    this.displayName,
  });

  final String tenantId;
  final String objectId;
  final String userPrincipalName;
  final String? displayName;
}

enum PilotDirectoryFailure {
  invalidAddress,
  inactiveOwner,
  permissionUnavailable,
  notFound,
  unexpectedIdentity,
  unavailable,
}

class PilotDirectoryException implements Exception {
  const PilotDirectoryException(this.reason);

  final PilotDirectoryFailure reason;

  @override
  String toString() => switch (reason) {
    PilotDirectoryFailure.invalidAddress => 'Ungültiger Microsoft-Anmeldename.',
    PilotDirectoryFailure.inactiveOwner =>
      'Administratorsitzung nicht verfügbar.',
    PilotDirectoryFailure.permissionUnavailable =>
      'Microsoft-Verzeichnisberechtigung fehlt.',
    PilotDirectoryFailure.notFound =>
      'Microsoft-Konto nicht gefunden. Prüfe den exakten Anmeldenamen.',
    PilotDirectoryFailure.unexpectedIdentity =>
      'Microsoft-Konto konnte nicht eindeutig zugeordnet werden.',
    PilotDirectoryFailure.unavailable =>
      'Microsoft-Verzeichnis momentan nicht erreichbar.',
  };
}

/// A narrow read-only Graph client. The caller supplies an already authorized
/// delegated Graph token and an owner/session guard. Never exposes raw Graph
/// errors, tokens, unrelated user properties, or a bulk user search.
class PilotDirectoryLookup {
  PilotDirectoryLookup({
    required this.client,
    required this.tenantId,
    required this.ownerObjectId,
    required this.isActive,
  });

  final http.Client client;
  final String tenantId;
  final String ownerObjectId;
  final bool Function() isActive;

  static const _timeout = Duration(seconds: 20);
  static const _maximumBytes = 32 * 1024;
  static final _guid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _upn = RegExp(r'^[^\s@/\\?#]+@[^\s@/\\?#]+\.[^\s@/\\?#]+$');

  static String normalizeUpn(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized.length > 254 ||
        !_upn.hasMatch(normalized) ||
        normalized.contains('#ext#') ||
        normalized.codeUnits.any((c) => c < 33 || c == 127)) {
      throw const PilotDirectoryException(PilotDirectoryFailure.invalidAddress);
    }
    return normalized;
  }

  static bool validObjectId(String value) =>
      _guid.hasMatch(value) && value != '00000000-0000-0000-0000-000000000000';

  void _requireOwner(MicrosoftUser owner) {
    if (!isActive() ||
        !validObjectId(tenantId) ||
        !validObjectId(ownerObjectId) ||
        owner.tenantId.toLowerCase() != tenantId ||
        owner.id.toLowerCase() != ownerObjectId) {
      throw const PilotDirectoryException(PilotDirectoryFailure.inactiveOwner);
    }
  }

  Future<PilotDirectoryAccount> resolveExact({
    required MicrosoftUser owner,
    required String graphToken,
    required String address,
  }) async {
    _requireOwner(owner);
    final target = normalizeUpn(address);
    if (graphToken.isEmpty || graphToken.length > 16384) {
      throw const PilotDirectoryException(
        PilotDirectoryFailure.permissionUnavailable,
      );
    }
    // Confirm which account owns the delegated token before any lookup.
    final own = await _read('me', graphToken);
    _requireOwner(owner);
    if (own['id'] is! String ||
        (own['id'] as String).toLowerCase() != ownerObjectId) {
      throw const PilotDirectoryException(
        PilotDirectoryFailure.unexpectedIdentity,
      );
    }
    final result = await _read(target, graphToken, directory: true);
    _requireOwner(owner);
    final id = result['id'];
    final login = result['userPrincipalName'];
    if (id is! String ||
        !validObjectId(id.toLowerCase()) ||
        login is! String ||
        login.toLowerCase() != target) {
      throw const PilotDirectoryException(
        PilotDirectoryFailure.unexpectedIdentity,
      );
    }
    return PilotDirectoryAccount(
      tenantId: tenantId,
      objectId: id.toLowerCase(),
      userPrincipalName: target,
      displayName: _displayName(result['displayName']),
    );
  }

  static String? _displayName(Object? raw) =>
      raw is String &&
          raw.trim().isNotEmpty &&
          raw.length <= 160 &&
          !raw.codeUnits.any((c) => c < 32 || c == 127)
      ? raw.trim()
      : null;

  Future<Map<String, dynamic>> _read(
    String target,
    String token, {
    bool directory = false,
  }) async {
    // Segment encoding, rather than interpolating a user-controlled URL.
    final uri = Uri(
      scheme: 'https',
      host: 'graph.microsoft.com',
      pathSegments: ['v1.0', if (directory) 'users', target],
      queryParameters: {
        r'$select': directory
            ? 'id,userPrincipalName,displayName'
            : 'id,userPrincipalName',
      },
    );
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json';
    try {
      final response = await client.send(request).timeout(_timeout);
      if (response.statusCode != 200) {
        try {
          await response.stream.listen((_) {}).cancel().timeout(_timeout);
        } catch (_) {}
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw const PilotDirectoryException(
            PilotDirectoryFailure.permissionUnavailable,
          );
        }
        if (directory && response.statusCode == 404) {
          throw const PilotDirectoryException(PilotDirectoryFailure.notFound);
        }
        throw const PilotDirectoryException(PilotDirectoryFailure.unavailable);
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(_timeout)) {
        if (bytes.length + chunk.length > _maximumBytes) {
          throw const PilotDirectoryException(
            PilotDirectoryFailure.unexpectedIdentity,
          );
        }
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        throw const PilotDirectoryException(
          PilotDirectoryFailure.unexpectedIdentity,
        );
      }
      return decoded;
    } on PilotDirectoryException {
      rethrow;
    } on FormatException {
      throw const PilotDirectoryException(
        PilotDirectoryFailure.unexpectedIdentity,
      );
    } catch (_) {
      throw const PilotDirectoryException(PilotDirectoryFailure.unavailable);
    }
  }
}
