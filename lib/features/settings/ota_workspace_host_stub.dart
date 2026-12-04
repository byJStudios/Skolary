import 'package:material_ui/material_ui.dart';

import '../../core/updates/ota_install_preparation.dart';

class OtaWorkspaceHost extends StatelessWidget {
  const OtaWorkspaceHost({
    super.key,
    required this.enabled,
    required this.language,
    required this.safeToNotify,
    this.onOpenUpdates,
    this.prepareWorkspace,
    required this.child,
    this.ownerTokenProvider,
  });
  final bool enabled;
  final String language;
  final bool Function() safeToNotify;
  final VoidCallback? onOpenUpdates;
  final OtaWorkspacePreparation? prepareWorkspace;
  final Widget child;
  final Future<String> Function()? ownerTokenProvider;
  @override
  Widget build(BuildContext context) => child;
}
