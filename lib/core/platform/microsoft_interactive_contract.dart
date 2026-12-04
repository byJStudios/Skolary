import '../microsoft_user.dart';

typedef MicrosoftCodeExchange = Future<Map<String, dynamic>> Function({
  required String code,
  required String verifier,
  required String redirectUri,
});
typedef MicrosoftReadUser = Future<MicrosoftUser> Function(String accessToken);
typedef MicrosoftSaveSession = Future<void> Function({
  required MicrosoftUser user,
  required String refreshToken,
});
