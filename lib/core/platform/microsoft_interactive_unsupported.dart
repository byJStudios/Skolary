import '../microsoft_user.dart';
import 'microsoft_interactive_contract.dart';

Future<MicrosoftUser> signInWithPlatform({
  required String clientId,
  required String tenantId,
  required String scopes,
  required MicrosoftCodeExchange exchangeCode,
  required MicrosoftReadUser readUser,
  required MicrosoftSaveSession saveSession,
  required Future<void> Function() clearSession,
}) async {
  throw UnsupportedError(
    'Interactive Microsoft sign-in is not configured on this platform.',
  );
}
