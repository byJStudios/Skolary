// SPDX-License-Identifier: LGPL-3.0-only
// Adapted from Mornye lib/widgets/update_dialog.dart at a9aeac6.
// Label moved to the surrounding row. See docs/unit05.md.
import 'package:material_ui/material_ui.dart';

class OtaVersionChip extends StatelessWidget {
  final String version;

  final ColorScheme colorScheme;
  final bool isNew;

  const OtaVersionChip({
    required this.version,
    super.key,
    required this.colorScheme,
    this.isNew = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isNew
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        version,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: isNew
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSurfaceVariant,
          fontWeight: isNew ? FontWeight.bold : FontWeight.w500,
        ),
      ),
    );
  }
}
