import '../microsoft_session_exception.dart';
import '../microsoft_user.dart';

/// Transient result from the browser OAuth library; never serialized.
class BrowserIdentityGrant {
  const BrowserIdentityGrant({
    required this.tenantId,
    required this.objectId,
    required this.accessToken,
  });

  final String tenantId;
  final String objectId;
  final String accessToken;
}

abstract interface class BrowserIdentityTransport {
  Future<BrowserIdentityGrant> signIn();
  Future<void> clear();
}

abstract interface class BrowserAdmissionTransport {
  Future<BrowserIdentityGrant> acquireAdmission({
    required String tenantId,
    required String objectId,
    required String scope,
  });
}

abstract interface class BrowserCombinedSignInTransport {
  Future<BrowserIdentityGrant> signInWithOneDrive();
}

class BrowserAppFolderAuthorizationRequired extends MicrosoftSessionException {
  const BrowserAppFolderAuthorizationRequired()
    : super('OneDrive needs interactive authorization.');
}

/// Fixed support codes from the browser bridge; unknown values are sanitized.
class BrowserAppFolderFailure extends MicrosoftSessionException {
  BrowserAppFolderFailure(String code)
    : diagnosticCode =
          const {'A01', 'A02', 'A03', 'A04', 'A05', 'A06', 'A07'}.contains(code)
          ? code
          : 'A05',
      super('OneDrive authorization could not be completed.');

  final String diagnosticCode;
}

abstract interface class BrowserExitGuardTransport {
  Future<void> preventRestore();
}

abstract interface class BrowserRestoreTransport {
  Future<BrowserIdentityGrant?> restore();
}

abstract interface class BrowserAppFolderTransport {
  Future<BrowserIdentityGrant> acquireAppFolder({
    required String tenantId,
    required String objectId,
    required bool interactive,
  });
}

/// Browser authentication is isolated from native refresh-token persistence.
/// The app still independently checks the tenant and Microsoft Graph identity.
class BrowserIdentitySession {
  BrowserIdentitySession({
    required this.transport,
    required this.expectedTenant,
    required this.verifyGraph,
  });

  final BrowserIdentityTransport transport;
  final String expectedTenant;
  final Future<MicrosoftUser> Function(String) verifyGraph;
  bool _busy = false;
  MicrosoftUser? _verified;
  Future<String>? _silentAppFolder;

  MicrosoftUser? get verifiedUser => _verified;

  Future<MicrosoftUser?> restore() async {
    final source = transport;
    if (_busy) {
      throw const MicrosoftSessionException('Browser authentication busy.');
    }
    if (_verified != null) return _verified;
    if (source is! BrowserRestoreTransport) return null;
    _busy = true;
    try {
      final grant = await (source as BrowserRestoreTransport).restore();
      if (grant == null) return null;
      if (grant.tenantId.toLowerCase() != expectedTenant.toLowerCase() ||
          grant.objectId.isEmpty ||
          grant.accessToken.isEmpty) {
        await transport.clear();
        throw const MicrosoftSessionException('Microsoft account mismatch.');
      }
      final verified = await verifyGraph(grant.accessToken);
      if (verified.id.toLowerCase() != grant.objectId.toLowerCase() ||
          verified.tenantId.toLowerCase() != expectedTenant.toLowerCase()) {
        await transport.clear();
        throw const MicrosoftSessionException('Microsoft account mismatch.');
      }
      _verified = verified;
      return verified;
    } catch (_) {
      _verified = null;
      throw const MicrosoftSessionException(
        'Sitzung konnte nicht automatisch erneuert werden. Erneut anmelden oder Verbindung pruefen.',
      );
    } finally {
      _busy = false;
    }
  }

  Future<MicrosoftUser> signIn({bool connectOneDrive = false}) async {
    if (_busy || _verified != null) {
      throw const MicrosoftSessionException(
        'Bitte die aktuelle Browser-Anmeldung zuerst beenden.',
      );
    }
    _busy = true;
    try {
      final source = transport;
      if (connectOneDrive && source is! BrowserCombinedSignInTransport) {
        throw const MicrosoftSessionException(
          'Combined browser sign-in unavailable.',
        );
      }
      final grant = connectOneDrive
          ? await (source as BrowserCombinedSignInTransport)
                .signInWithOneDrive()
          : await source.signIn();
      if (grant.tenantId.toLowerCase() != expectedTenant.toLowerCase() ||
          grant.objectId.isEmpty ||
          grant.accessToken.isEmpty) {
        throw const MicrosoftSessionException(
          'Microsoft-Konto stimmt nicht mit der Schulumgebung überein.',
        );
      }
      final verified = await verifyGraph(grant.accessToken);
      if (verified.id.toLowerCase() != grant.objectId.toLowerCase() ||
          verified.tenantId.toLowerCase() != expectedTenant.toLowerCase()) {
        throw const MicrosoftSessionException(
          'Graph bestätigt ein anderes Konto.',
        );
      }
      _verified = verified;
      return verified;
    } catch (error) {
      _verified = null;
      try {
        await transport.clear();
      } catch (_) {
        // Never expose authentication library error details or tokens.
      }
      if (error is MicrosoftSessionException) rethrow;
      throw const MicrosoftSessionException(
        'Browser-Anmeldung fehlgeschlagen. Bitte erneut versuchen.',
      );
    } finally {
      _busy = false;
    }
  }

  /// Only the already verified account may request the isolated AppFolder
  /// permission. A caller must explicitly opt into interactive acquisition.
  /// This foundation is not connected to production sync or the UI.
  Future<String> acquireAppFolderToken(
    MicrosoftUser expected, {
    bool interactive = false,
  }) async {
    final current = _verified;
    final cloud = transport;
    if (current == null ||
        cloud is! BrowserAppFolderTransport ||
        current.id.toLowerCase() != expected.id.toLowerCase() ||
        current.tenantId.toLowerCase() != expected.tenantId.toLowerCase()) {
      throw const MicrosoftSessionException(
        'OneDrive-Anmeldung für dieses Konto nicht verfügbar.',
      );
    }
    // Concurrent silent school/signature requests share one verified grant.
    // Interactive requests must retain their own explicit user gesture.
    final inFlight = _silentAppFolder;
    if (!interactive && inFlight != null) {
      final token = await inFlight;
      if (!identical(_verified, current)) {
        throw const MicrosoftSessionException('OneDrive session ended.');
      }
      return token;
    }
    if (_busy) {
      throw const MicrosoftSessionException('Browser authentication busy.');
    }
    final operation = _acquireAppFolder(
      cloud as BrowserAppFolderTransport,
      current,
      interactive: interactive,
    );
    if (!interactive) _silentAppFolder = operation;
    try {
      final token = await operation;
      if (!identical(_verified, current)) {
        throw const MicrosoftSessionException('OneDrive session ended.');
      }
      return token;
    } finally {
      if (identical(_silentAppFolder, operation)) _silentAppFolder = null;
    }
  }

  Future<String> _acquireAppFolder(
    BrowserAppFolderTransport cloud,
    MicrosoftUser current, {
    required bool interactive,
  }) async {
    _busy = true;
    try {
      final result = await cloud.acquireAppFolder(
        tenantId: current.tenantId,
        objectId: current.id,
        interactive: interactive,
      );
      if (result.tenantId.toLowerCase() != current.tenantId.toLowerCase() ||
          result.objectId.toLowerCase() != current.id.toLowerCase() ||
          result.accessToken.isEmpty) {
        throw const MicrosoftSessionException(
          'OneDrive-Konto stimmt nicht überein.',
        );
      }
      return result.accessToken;
    } catch (error) {
      if (error is MicrosoftSessionException) rethrow;
      throw const MicrosoftSessionException(
        'OneDrive-Berechtigung konnte nicht bestätigt werden.',
      );
    } finally {
      _busy = false;
    }
  }

  Future<String> acquireAdmissionToken(
    MicrosoftUser expected,
    String scope,
  ) async {
    final current = _verified;
    final source = transport;
    if (_busy ||
        current == null ||
        source is! BrowserAdmissionTransport ||
        current.id.toLowerCase() != expected.id.toLowerCase() ||
        current.tenantId.toLowerCase() != expected.tenantId.toLowerCase()) {
      throw const MicrosoftSessionException('Admission session unavailable.');
    }
    _busy = true;
    try {
      final result = await (source as BrowserAdmissionTransport)
          .acquireAdmission(
            tenantId: current.tenantId,
            objectId: current.id,
            scope: scope,
          );
      if (result.tenantId.toLowerCase() != current.tenantId.toLowerCase() ||
          result.objectId.toLowerCase() != current.id.toLowerCase() ||
          result.accessToken.isEmpty) {
        throw const MicrosoftSessionException('Admission account mismatch.');
      }
      return result.accessToken;
    } finally {
      _busy = false;
    }
  }

  Future<void> preventRestore() async {
    final source = transport;
    if (source is! BrowserExitGuardTransport) {
      throw const MicrosoftSessionException('Browser exit guard unavailable.');
    }
    await (source as BrowserExitGuardTransport).preventRestore();
  }

  Future<void> signOut() async {
    if (_busy) {
      throw const MicrosoftSessionException(
        'Bitte die laufende Browser-Anmeldung zuerst abschließen.',
      );
    }
    _busy = true;
    _verified = null;
    try {
      await transport.clear();
    } catch (_) {
      throw const MicrosoftSessionException(
        'Browser-Sitzung konnte nicht vollständig gelöscht werden. Bitte Tab schließen.',
      );
    } finally {
      _busy = false;
    }
  }
}
