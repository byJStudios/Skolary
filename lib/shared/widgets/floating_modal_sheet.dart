import 'package:material_ui/material_ui.dart';

/// Floating modal frame matching the established More menu.
Future<T?> showSkolaryFloatingSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool showDragHandle = true,
  bool isScrollControlled = false,
  bool useSafeArea = true,
}) => showModalBottomSheet<T>(
  context: context,
  showDragHandle: false,
  useSafeArea: useSafeArea,
  isScrollControlled: isScrollControlled,
  backgroundColor: Colors.transparent,
  shape: const RoundedRectangleBorder(),
  builder: (routeContext) {
    final theme = Theme.of(routeContext);
    final colors = theme.colorScheme;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Material(
          key: const ValueKey('skolary-floating-sheet-frame'),
          color:
              theme.dialogTheme.backgroundColor ?? colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
            side: BorderSide(color: colors.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showDragHandle)
                Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: .5),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              Flexible(child: Builder(builder: builder)),
            ],
          ),
        ),
      ),
    );
  },
);
