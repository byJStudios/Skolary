class MicrosoftSessionException implements Exception {
  const MicrosoftSessionException(this.message);

  final String message;

  @override
  String toString() => message;
}
