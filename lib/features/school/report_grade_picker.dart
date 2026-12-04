import 'package:material_ui/material_ui.dart';

/// Compact official grade chooser: six large numeric targets rather than
/// repetitive full-width list entries. The caller owns persistence.
class JStudiosV075ReportGradePicker {
  const JStudiosV075ReportGradePicker._();

  static Future<int?> show(
    BuildContext context, {
    required String subject,
    required String semester,
    required String gradeLabel,
    required String cancelLabel,
    int? current,
  }) => showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$subject · $semester',
              style: Theme.of(sheetContext).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              gradeLabel,
              style: Theme.of(sheetContext).textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
            GridView.count(
              key: const ValueKey('rc4v3-report-grade-grid'),
              crossAxisCount: 3,
              childAspectRatio: 1.65,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var value = 1; value <= 6; value++)
                  Semantics(
                    label: '$gradeLabel $value',
                    button: true,
                    child: current == value
                        ? FilledButton(
                            onPressed: () => Navigator.pop(sheetContext, value),
                            child: Text(
                              '$value',
                              style: const TextStyle(fontSize: 25),
                            ),
                          )
                        : OutlinedButton(
                            onPressed: () => Navigator.pop(sheetContext, value),
                            child: Text(
                              '$value',
                              style: const TextStyle(fontSize: 25),
                            ),
                          ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: Text(cancelLabel),
            ),
          ],
        ),
      ),
    ),
  );
}
