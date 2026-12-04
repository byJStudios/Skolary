import 'package:material_ui/material_ui.dart';

class OtaUpdatePanel extends StatelessWidget {
  const OtaUpdatePanel({super.key, required this.language});
  static bool isAvailable(BuildContext context) => false;
  final String language;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
