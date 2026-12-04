import 'package:material_ui/material_ui.dart';

import '../../shared/design/adaptive_glass.dart';
import '../../shared/design/glass_theme.dart';

/// Version 0.4.3 - A softer One-UI-inspired profile action surface.
///
/// Acts as a presentation replacement for showMenu. It reuses the original
/// PopupMenuEntry values; the existing caller still handles edit/admin/logout.
Future<T?> showJStudiosProfileMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  RelativeRect? position,
  PopupMenuPositionBuilder? positionBuilder,
  T? initialValue,
  double? elevation,
  Color? shadowColor,
  Color? surfaceTintColor,
  ShapeBorder? shape,
  Color? color,
  BoxConstraints? constraints,
  Clip clipBehavior = Clip.none,
  bool useRootNavigator = false,
  AnimationStyle? popUpAnimationStyle,
  RouteSettings? routeSettings,
}) {
  // Parameters describing the old anchored popup are intentionally accepted
  // for compatibility. Positioning is instead adaptive to available width.
  final glassTokens = JStudiosV073GlassTheme.of(context);
  final sigma = (glassTokens.blurStrength * 24 / 18)
      .clamp(0.0, 30.0)
      .toDouble();
  final blurActive = JStudiosGlassPolicy.navigationEnabled(
    JStudiosRenderingExperiment.of(context),
    glassTokens.blurEnabled,
    sigma,
  );
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.38),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 235),
    routeSettings: routeSettings,
    pageBuilder: (dialogContext, _, _) {
      final theme = Theme.of(dialogContext);
      final colors = theme.colorScheme;
      final screenWidth = MediaQuery.sizeOf(dialogContext).width;
      final isOled = theme.scaffoldBackgroundColor == Colors.black;
      final surface = (isOled ? Colors.black : colors.surfaceContainerHigh)
          .withValues(alpha: isOled ? 0.91 : 0.88);
      final outline = isOled
          ? const Color(0xFF343540)
          : colors.outlineVariant.withValues(alpha: 0.42);

      return Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
            child: Align(
              alignment: screenWidth >= 600
                  ? Alignment.bottomLeft
                  : Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: screenWidth >= 600 ? 425 : 500,
                  maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.76,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(32),
                  child: BackdropFilter(
                    enabled: blurActive,
                    filter: JStudiosBlurFilters.forSigma(
                      blurActive ? sigma : 0,
                    ),
                    child: Material(
                      color: surface,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(32),
                        side: BorderSide(color: outline),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                margin: const EdgeInsets.only(
                                  top: 2,
                                  bottom: 14,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.onSurfaceVariant.withValues(
                                    alpha: 0.40,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                            for (final item in items)
                              _ProfileMenuEntry<T>(
                                entry: item,
                                onChoose: (value) =>
                                    Navigator.of(dialogContext).pop(value),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.055),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _ProfileMenuEntry<T> extends StatelessWidget {
  const _ProfileMenuEntry({required this.entry, required this.onChoose});

  final PopupMenuEntry<T> entry;
  final ValueChanged<T?> onChoose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    if (entry is PopupMenuDivider) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 12),
        child: Divider(
          thickness: 0.8,
          color: colors.outlineVariant.withValues(alpha: 0.55),
        ),
      );
    }

    if (entry is PopupMenuItem<T>) {
      final item = entry as PopupMenuItem<T>;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: !item.enabled
                ? null
                : () {
                    item.onTap?.call();
                    onChoose(item.value);
                  },
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: item.enabled ? 14 : 10,
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: item.enabled
                      ? colors.onSurface
                      : colors.onSurfaceVariant,
                  fontWeight: item.enabled ? FontWeight.w500 : FontWeight.w600,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: colors.onSurfaceVariant, size: 23),
                  child: item.child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Forward-compatible fallback if a future Flutter menu entry differs.
    return entry;
  }
}
