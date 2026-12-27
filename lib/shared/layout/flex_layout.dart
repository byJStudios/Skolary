import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import '../../features/dashboard/dashboard.dart';
import 'flex_mode.dart';
import '../design/glass_theme.dart';

/// Reusable geometry for a real half-opened foldable.
///
/// All coordinates in this class are LOCAL to the available content area,
/// not to the full device screen. This is important when the app has an
/// AppBar, a navigation rail, SafeArea insets or an application UI scale.
class JStudiosV047PaneGeometry {
  const JStudiosV047PaneGeometry({
    required this.information,
    required this.controls,
  });

  final Rect information;
  final Rect controls;

  static JStudiosV047PaneGeometry? resolve({
    required Size size,
    required Rect localFold,
    required JStudiosFlexPosture posture,
    double padding = 12,
    double foldClearance = 18,
    double minimumPaneExtent = 110,
    double bottomInset = 0,
  }) {
    if (!size.width.isFinite ||
        !size.height.isFinite ||
        size.width <= 0 ||
        size.height <= 0) {
      return null;
    }

    if (posture == JStudiosFlexPosture.tabletop) {
      final topEnd = localFold.top - foldClearance;
      final bottomStart = localFold.bottom + foldClearance;
      final topHeight = topEnd - padding;
      final bottomHeight = size.height - padding - bottomInset - bottomStart;
      if (topHeight < minimumPaneExtent ||
          bottomHeight < minimumPaneExtent ||
          size.width - 2 * padding < 200) {
        return null;
      }
      return JStudiosV047PaneGeometry(
        information: Rect.fromLTRB(
          padding,
          padding,
          size.width - padding,
          topEnd,
        ),
        controls: Rect.fromLTRB(
          padding,
          bottomStart,
          size.width - padding,
          size.height - padding - bottomInset,
        ),
      );
    }

    if (posture == JStudiosFlexPosture.book) {
      final leftEnd = localFold.left - foldClearance;
      final rightStart = localFold.right + foldClearance;
      final leftWidth = leftEnd - padding;
      final rightWidth = size.width - padding - rightStart;
      // The left pane is primarily read-only information and can be
      // narrower than the interactive controls pane. This matters when a
      // navigation rail and a real book hinge reduce available width.
      final infoMinimum = minimumPaneExtent < 152 ? 152.0 : minimumPaneExtent;
      final controlsMinimum = minimumPaneExtent < 230
          ? 230.0
          : minimumPaneExtent;
      if (leftWidth < infoMinimum ||
          rightWidth < controlsMinimum ||
          size.height - 2 * padding < 200) {
        return null;
      }
      return JStudiosV047PaneGeometry(
        information: Rect.fromLTRB(
          padding,
          padding,
          leftEnd,
          size.height - padding - bottomInset,
        ),
        controls: Rect.fromLTRB(
          rightStart,
          padding,
          size.width - padding,
          size.height - padding - bottomInset,
        ),
      );
    }

    return null;
  }
}

/// Generic fold-aware two-pane engine. Later modules can reuse this widget
/// with their own read-only and interactive content.
///
/// Flutter's DisplayFeature.bounds are expressed in the window coordinate
/// system. RenderBox.globalToLocal converts them to this widget's CONTENT
/// coordinates, including the offset caused by the app bar / navigation rail.
class JStudiosV047AdaptivePanes extends StatefulWidget {
  const JStudiosV047AdaptivePanes({
    super.key,
    required this.information,
    required this.controls,
    required this.fallback,
    this.oled = false,
    this.controlsFill = false,
  });

  final Widget information;
  final Widget controls;
  final Widget fallback;
  final bool oled;
  final bool controlsFill;

  @override
  State<JStudiosV047AdaptivePanes> createState() =>
      _JStudiosV047AdaptivePanesState();
}

class _JStudiosV047AdaptivePanesState extends State<JStudiosV047AdaptivePanes> {
  final GlobalKey _contentKey = GlobalKey(debugLabel: 'v047-content-origin');
  Rect? _lastFeatureBounds;
  Rect? _localFold;
  JStudiosFlexPosture? _lastPosture;

  ui.DisplayFeature? _activeFold(List<ui.DisplayFeature> features) {
    for (final feature in features) {
      final isFold =
          feature.type == ui.DisplayFeatureType.fold ||
          feature.type == ui.DisplayFeatureType.hinge;
      if (isFold &&
          feature.state == ui.DisplayFeatureState.postureHalfOpened &&
          (feature.bounds.width > 0 || feature.bounds.height > 0)) {
        return feature;
      }
    }
    return null;
  }

  void _updateLocalFold(
    ui.DisplayFeature feature,
    JStudiosFlexPosture posture,
  ) {
    if (!mounted) return;
    final renderObject = _contentKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;

    final topLeft = renderObject.globalToLocal(feature.bounds.topLeft);
    final bottomRight = renderObject.globalToLocal(feature.bounds.bottomRight);
    final next = Rect.fromPoints(topLeft, bottomRight);
    if (_localFold == next &&
        _lastFeatureBounds == feature.bounds &&
        _lastPosture == posture) {
      return;
    }

    setState(() {
      _localFold = next;
      _lastFeatureBounds = feature.bounds;
      _lastPosture = posture;
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final feature = _activeFold(media.displayFeatures);
    final posture = JStudiosV046Posture.detect(media.displayFeatures);

    // Keep the same render box mounted in both flat and Flex Mode, so the
    // window-space fold can be converted to genuine local content coordinates.
    if (feature != null && posture != JStudiosFlexPosture.normal) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateLocalFold(feature, posture);
      });
    }

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motion = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final measured =
        feature != null &&
            _lastFeatureBounds == feature.bounds &&
            _lastPosture == posture
        ? _localFold
        : null;

    return SizedBox.expand(
      key: _contentKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final geometry = measured == null
              ? null
              : JStudiosV047PaneGeometry.resolve(
                  size: constraints.biggest,
                  localFold: measured,
                  posture: posture,
                  // Keep the rounded bottom border above Android gestures.
                  // A small fixed margin also covers systems reporting zero.
                  bottomInset: MediaQuery.viewPaddingOf(context).bottom > 0
                      ? MediaQuery.viewPaddingOf(context).bottom + 8
                      : 18,
                );

          // Do not silently discard the information panel when a split is
          // physically impossible. The full responsive page remains usable.
          final Widget scene;
          if (geometry == null) {
            scene = KeyedSubtree(
              key: const ValueKey('v048-normal-scene'),
              child: widget.fallback,
            );
          } else {
            scene = Stack(
              key: const ValueKey('v048-flex-scene'),
              fit: StackFit.expand,
              children: [
                AnimatedPositioned.fromRect(
                  key: const ValueKey('v048-information-position'),
                  rect: geometry.information,
                  // A fold feature moves in LOCAL coordinates when the rail animates.
                  // Do not chase a moving target with another 240-ms tween.
                  duration: Duration.zero,
                  curve: Curves.linear,
                  child: _pane(
                    context,
                    const ValueKey('v047-information-pane'),
                    widget.information,
                  ),
                ),
                AnimatedPositioned.fromRect(
                  key: const ValueKey('v048-controls-position'),
                  rect: geometry.controls,
                  // A fold feature moves in LOCAL coordinates when the rail animates.
                  // Do not chase a moving target with another 240-ms tween.
                  duration: Duration.zero,
                  curve: Curves.linear,
                  child: _pane(
                    context,
                    const ValueKey('v047-controls-pane'),
                    widget.controls,
                    fill: widget.controlsFill,
                  ),
                ),
              ],
            );
          }

          // Cross-fade and slightly scale the entire layout when entering or
          // leaving Flex Mode. While already folded, AnimatedPositioned also
          // interpolates the two panes when the fold orientation changes.
          return AnimatedSwitcher(
            duration: motion,
            reverseDuration: motion,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                fit: StackFit.expand,
                children: [...previousChildren, ?currentChild],
              );
            },
            transitionBuilder: (child, animation) {
              return FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.985, end: 1.0).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeOutCubic,
                    ),
                  ),
                  child: child,
                ),
              );
            },
            child: scene,
          );
        },
      ),
    );
  }

  Widget _pane(
    BuildContext context,
    Key key,
    Widget content, {
    bool fill = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final tokens = JStudiosV073GlassTheme.of(context);
    final radius = BorderRadius.circular(26);
    return Material(
      key: key,
      color: widget.oled ? tokens.low : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: widget.oled
              ? tokens.outline
              : colors.outlineVariant.withValues(alpha: 0.40),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: fill
          ? Padding(padding: const EdgeInsets.all(18), child: content)
          : ListView(
              primary: false,
              padding: const EdgeInsets.all(18),
              children: [content],
            ),
    );
  }
}

/// v0.4.7 implementation of the Nintendo-3DS-inspired dashboard:
/// upper/left = read-only metrics; lower/right = interactive module controls.
class JStudiosV047FlexDashboard extends StatelessWidget {
  const JStudiosV047FlexDashboard({
    super.key,
    required this.settings,
    required this.texts,
    required this.onNavigate,
  });

  final AppSettingsController settings;
  final AppStrings texts;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    return JStudiosV047AdaptivePanes(
      oled: settings.themeMode == AppThemeMode.oled,
      fallback: JStudiosDashboard(
        settings: settings,
        texts: texts,
        onNavigate: onNavigate,
      ),
      information: _information(context),
      controls: _controls(context),
    );
  }

  Widget _information(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.splitscreen_rounded, color: colors.primary, size: 20),
            const SizedBox(width: 8),
            Text(
              'Flex Mode',
              style: textTheme.labelLarge?.copyWith(color: colors.primary),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          texts('dashboard'),
          style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        _metric(
          context,
          Icons.school_rounded,
          texts('average'),
          settings.hideGradePreviews ? texts('hidden') : texts('noData'),
        ),
        const SizedBox(height: 14),
        _metric(
          context,
          Icons.event_busy_rounded,
          texts('absenceStats'),
          texts('noData'),
        ),
        const SizedBox(height: 14),
        _metric(
          context,
          Icons.cloud_off_rounded,
          texts('syncStatus'),
          texts('notConnected'),
        ),
      ],
    );
  }

  Widget _metric(
    BuildContext context,
    IconData icon,
    String title,
    String value,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: colors.primary, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 3),
              Text(value),
            ],
          ),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final shortcuts = JStudiosDashboard.shortcutIds(settings);
    final textTheme = Theme.of(context).textTheme;
    Widget button(String id) {
      final (key, label, icon) = JStudiosDashboard.shortcutActions[id]!;
      final create = id == 'grades'
          ? FilledButton.icon
          : FilledButton.tonalIcon;
      return create(
        key: ValueKey('v047-open-$key'),
        onPressed: () =>
            onNavigate(AppSettingsController.navigationModuleIds.indexOf(id)),
        icon: Icon(id == 'calendar' ? Icons.event_busy_rounded : icon),
        label: Text(texts(label)),
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: const StadiumBorder(),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shortcuts.isNotEmpty) ...[
          Text(
            texts('quickActions'),
            style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: shortcuts.map(button).toList(),
          ),
          const SizedBox(height: 14),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _moduleChip(Icons.analytics_outlined, texts('report'), 3),
            _moduleChip(Icons.tune_outlined, texts('subjects'), 4),
            _moduleChip(Icons.settings_outlined, texts('settings'), 5),
          ],
        ),
      ],
    );
  }

  Widget _moduleChip(IconData icon, String label, int index) {
    return ActionChip(
      onPressed: () => onNavigate(index),
      avatar: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}

/// An information pane for the EXISITING editor in Book/Tabletop posture.
/// This is not a second form and never owns or stores school data.
class JStudiosV047FormOverview extends StatelessWidget {
  const JStudiosV047FormOverview({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.details = const [],
  });

  final IconData icon;
  final String title;
  final String description;
  final List<String> details;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 22, color: colors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: theme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(description, style: theme.bodySmall),
        const SizedBox(height: 14),
        for (final item in details)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 16,
                  color: colors.primary,
                ),
                const SizedBox(width: 7),
                Expanded(child: Text(item, style: theme.bodySmall)),
              ],
            ),
          ),
      ],
    );
  }
}

/// A SINGLE mounted editor and a contextual read-only pane in Flex Mode.
/// Keeping the interactive child in the first, stable Stack slot preserves
/// unsaved form fields, signature strokes and dialog state when folding.
class JStudiosV047FoldSafeForm extends StatefulWidget {
  const JStudiosV047FoldSafeForm({
    super.key,
    required this.child,
    this.information,
  });

  final Widget child;
  final Widget? information;

  @override
  State<JStudiosV047FoldSafeForm> createState() =>
      _JStudiosV047FoldSafeFormState();
}

class _JStudiosV047FoldSafeFormState extends State<JStudiosV047FoldSafeForm> {
  final GlobalKey _originKey = GlobalKey(debugLabel: 'v075-b22-form-origin');
  Rect? _foldBounds;
  Rect? _localFold;
  JStudiosFlexPosture? _posture;

  void _measure(ui.DisplayFeature feature, JStudiosFlexPosture posture) {
    if (!mounted) return;
    final renderObject = _originKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final fold = Rect.fromPoints(
      renderObject.globalToLocal(feature.bounds.topLeft),
      renderObject.globalToLocal(feature.bounds.bottomRight),
    );
    if (_localFold == fold &&
        _foldBounds == feature.bounds &&
        _posture == posture) {
      return;
    }
    setState(() {
      _foldBounds = feature.bounds;
      _localFold = fold;
      _posture = posture;
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final posture = JStudiosV046Posture.detect(media.displayFeatures);
    ui.DisplayFeature? feature;
    for (final candidate in media.displayFeatures) {
      if ((candidate.type == ui.DisplayFeatureType.fold ||
              candidate.type == ui.DisplayFeatureType.hinge) &&
          candidate.state == ui.DisplayFeatureState.postureHalfOpened &&
          (candidate.bounds.width > 0 || candidate.bounds.height > 0)) {
        feature = candidate;
        break;
      }
    }
    if (feature != null && posture != JStudiosFlexPosture.normal) {
      final current = feature;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _measure(current, posture),
      );
    }
    return SizedBox.expand(
      key: _originKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fold =
              feature != null &&
                  _posture == posture &&
                  _foldBounds == feature.bounds
              ? _localFold
              : null;
          final geometry = fold == null || widget.information == null
              ? null
              : JStudiosV047PaneGeometry.resolve(
                  size: constraints.biggest,
                  localFold: fold,
                  posture: posture,
                  bottomInset: MediaQuery.viewPaddingOf(context).bottom > 0
                      ? MediaQuery.viewPaddingOf(context).bottom + 8
                      : 18,
                );
          final full = Rect.fromLTWH(
            0,
            0,
            constraints.maxWidth,
            constraints.maxHeight,
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                key: const ValueKey('v075-b22-single-form-slot'),
                rect: geometry?.controls ?? full,
                // Exactly the same widget instance is retained in this slot.
                child: widget.child,
              ),
              if (geometry != null && widget.information != null)
                Positioned.fromRect(
                  key: const ValueKey('v075-b22-form-context-pane'),
                  rect: geometry.information,
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                      side: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListView(
                      padding: const EdgeInsets.all(15),
                      children: [widget.information!],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
