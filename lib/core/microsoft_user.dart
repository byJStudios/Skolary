/// Identity shared by authentication, profile and data modules.
class MicrosoftUser {
  const MicrosoftUser({
    required this.id,
    required this.tenantId,
    required this.email,
    required this.displayName,
  });

  final String id;
  final String tenantId;
  final String email;
  final String displayName;
}
