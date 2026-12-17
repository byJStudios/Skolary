import '../../shared/widgets/skolary_wordmark.dart';
import 'windows_caption.dart';

import 'dart:ui' show DisplayFeatureType, DisplayFeatureState;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart';
import '../../core/navigation_insets.dart';
import '../../shared/design/adaptive_glass.dart';
import '../../shared/design/glass_panel.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/design/prism_surface.dart';

// Skolary by JStudios
// Version 0.4.0 - Adaptive One UI Navigation
//
// Compact: schwebende Bottom-Pill
// Medium: Navigation Rail
// Expanded: Desktop-Sidebar
//
// Keine geraetespezifischen Modellnamen.
// Das Layout reagiert auf die verfuegbare Breite.

enum JStudiosLayoutMode { compact, medium, expanded }

class JStudiosV040Navigation extends StatelessWidget {
  const JStudiosV040Navigation({
    this.glassEnabled = true,
    this.glassOpacity = 0.20,
    this.glassBlur = 18.0,
    super.key,
    required this.titles,
    required this.icons,
    required this.selectedIndex,
    required this.onSelect,
    required this.content,
    required this.onProfileTap,
    required this.profileLabel,
    required this.profileName,
    required this.moreLabel,
    this.openNavigationLabel = 'Navigation öffnen',
    this.previousWeekLabel = 'Vorige Woche',
    this.nextWeekLabel = 'Nächste Woche',
    this.pickDateLabel = 'Datum wählen',
    this.profilePhoto,
    this.oled = false,
    this.reduceMotion = false,
    this.calendarDaySelection,
    this.onCalendarPickDate,
    this.pinnedIndices = const [0, 1, 2],
    this.enabledIndices,
    this.railCollapseController,
    this.syncBadge,
    this.showDeveloperBadge = false,
    this.language,
    this.brandSession,
  });

  final List<int> pinnedIndices;

  /// Null keeps all modules enabled for existing standalone widget callers.
  final List<int>? enabledIndices;

  /// Optional single owner shared by the body rail and compact AppBar control.
  /// Unbound standalone navigation widgets keep their prior behavior.
  final ValueNotifier<bool>? railCollapseController;

  /// Non-invasive cloud status action, shared with the settings panel.
  final Widget? syncBadge;
  final bool showDeveloperBadge;
  final String? language;
  final SkolaryWordmarkSession? brandSession;
  bool _isEnabled(int index) =>
      index >= 0 &&
      index < titles.length &&
      (enabledIndices == null || enabledIndices!.contains(index));
  final List<String> titles;
  final List<IconData> icons;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final Widget content;
  final VoidCallback onProfileTap;

  final String profileLabel;
  final String profileName;
  final String moreLabel;
  final String openNavigationLabel;
  final String previousWeekLabel;
  final String nextWeekLabel;
  final String pickDateLabel;
  final Uint8List? profilePhoto;

  final bool oled;
  final bool glassEnabled;
  final double glassOpacity;
  final double glassBlur;
  final bool reduceMotion;

  /// The week notifier is owned by ManagerHome, never a global singleton.
  final ValueNotifier<DateTime>? calendarDaySelection;
  final VoidCallback? onCalendarPickDate;

  static JStudiosLayoutMode modeForWidth(double width) {
    if (width < 600) {
      return JStudiosLayoutMode.compact;
    }

    if (width < 1000) {
      return JStudiosLayoutMode.medium;
    }

    return JStudiosLayoutMode.expanded;
  }

  Duration get _duration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 240);

  Color _surface(ColorScheme colors) {
    return oled ? Colors.black : colors.surfaceContainerLow;
  }

  Color _navigationSurface(ColorScheme colors) {
    return colors.surfaceContainerHigh;
  }

  Color _outline(ColorScheme colors) {
    return oled
        ? colors.outline
        : colors.outlineVariant.withValues(alpha: 0.40);
  }

  ThemeData _designTheme(ThemeData oldTheme) {
    final colors = oldTheme.colorScheme;
    final outline = _outline(colors);

    final tokens =
        oldTheme.extension<JStudiosV073GlassTheme>() ??
        JStudiosV073GlassTheme.defaults;
    return oldTheme.copyWith(
      scaffoldBackgroundColor: _surface(colors),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: const EdgeInsets.all(4),
        color: oled ? tokens.glass : _surface(colors),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: outline, width: oled ? 1 : 0.75),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 46)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 46)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
          ),
        ),
      ),
    );
  }

  Widget _avatar(BuildContext context, {double radius = 21}) {
    final colors = Theme.of(context).colorScheme;

    return CircleAvatar(
      radius: radius,
      backgroundColor: oled
          ? const Color(0xFF22242B)
          : colors.surfaceContainerHighest,
      foregroundImage: profilePhoto == null ? null : MemoryImage(profilePhoto!),
      child: profilePhoto == null
          ? Icon(
              Icons.person_outline_rounded,
              size: radius * 1.14,
              color: colors.onSurfaceVariant,
            )
          : null,
    );
  }

  Widget _profileButton(BuildContext context, {bool showName = false}) {
    final colors = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('v040-profile'),
        borderRadius: BorderRadius.circular(28),
        onTap: onProfileTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: showName ? 12 : 5,
            vertical: 7,
          ),
          child: showName
              ? Row(
                  children: [
                    _avatar(context),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            profileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            profileLabel,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_up_rounded, size: 19),
                  ],
                )
              : Tooltip(
                  message: profileLabel,
                  child: _avatar(context, radius: 20),
                ),
        ),
      ),
    );
  }

  // Ordinary destination selection retains its alpha animation. A design
  // switch changes only the palette underneath that selection state.
  Widget _selectionSurface(
    BuildContext context, {
    required bool selected,
    required double opacity,
    required Widget child,
  }) {
    if (!oled) return child;
    final palette = JStudiosV073GlassTheme.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? opacity : 0),
      duration: _duration,
      curve: Curves.easeOutCubic,
      builder: (context, amount, child) => PrismDecoratedBox(
        palette: palette,
        decoration: (tokens) => BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          color: tokens.accent.withValues(alpha: amount),
        ),
        child: child!,
      ),
      child: child,
    );
  }

  Widget _navigationItem(
    BuildContext context, {
    required int index,
    required bool expanded,
  }) {
    final colors = Theme.of(context).colorScheme;
    final selected = selectedIndex == index;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('v040-nav-$index'),
        onTap: () => onSelect(index),
        borderRadius: BorderRadius.circular(24),
        child: _selectionSurface(
          context,
          selected: selected,
          opacity: .18,
          child: AnimatedContainer(
            duration: _duration,
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: expanded ? 15 : 9,
              vertical: expanded ? 13 : 10,
            ),
            decoration: oled
                ? null
                : BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    color: selected
                        ? colors.primary.withValues(alpha: 0.15)
                        : Colors.transparent,
                  ),
            child: Row(
              mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
              children: [
                PrismTint(
                  enabled: oled && selected,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                  buildGlyph: (color) =>
                      Icon(icons[index], size: 23, color: color),
                ),
                if (expanded) ...[
                  const SizedBox(width: 15),
                  Expanded(
                    child: Text(
                      titles[index],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One source of truth for the user's per-profile pinned navigation.
  /// Unpinned modules remain accessible through "Mehr", not in the rail.
  List<int> _configuredPins() {
    final unique = <int>{};
    for (final id in pinnedIndices) {
      if (_isEnabled(id)) unique.add(id);
    }
    return unique.toList(growable: false);
  }

  Widget _railMoreButton(BuildContext context, {required bool expanded}) {
    final colors = Theme.of(context).colorScheme;
    final selected = !_configuredPins().contains(selectedIndex);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('v075-rc5-rail-more'),
        onTap: () => _openMore(context),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: expanded ? 15 : 9,
            vertical: expanded ? 11 : 10,
          ),
          child: Row(
            mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
            children: [
              PrismTint(
                enabled: oled && selected,
                color: selected ? colors.primary : colors.onSurfaceVariant,
                buildGlyph: (color) =>
                    Icon(Icons.apps_rounded, size: 23, color: color),
              ),
              if (expanded) ...[
                const SizedBox(width: 15),
                Expanded(
                  child: Text(
                    moreLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _desktopSidebar(BuildContext context) {
    return Container(
      key: const ValueKey('jstudios-sidebar'),
      width: 248,
      decoration: BoxDecoration(color: Colors.transparent, border: null),
      child: SafeArea(
        top: false,
        right: false,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final i in _configuredPins())
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: _navigationItem(context, index: i, expanded: true),
                    ),
                  if (List<int>.generate(
                    titles.length,
                    (i) => i,
                  ).any((i) => _isEnabled(i) && !_configuredPins().contains(i)))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: _railMoreButton(context, expanded: true),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 14),
              child: _profileButton(context, showName: true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rail(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      key: const ValueKey('jstudios-rail'),
      width: 82,
      decoration: BoxDecoration(color: Colors.transparent, border: null),
      child: SafeArea(
        top: false,
        right: false,
        child: Column(
          children: [
            const SizedBox(height: 14),
            PrismTint(
              enabled: oled,
              color: colors.primary,
              buildGlyph: (color) =>
                  Icon(Icons.school_rounded, color: color, size: 26),
            ),
            const SizedBox(height: 25),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 13),
                children: [
                  for (final i in _configuredPins())
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Tooltip(
                        message: titles[i],
                        child: Center(
                          child: _navigationItem(
                            context,
                            index: i,
                            expanded: false,
                          ),
                        ),
                      ),
                    ),
                  if (List<int>.generate(
                    titles.length,
                    (i) => i,
                  ).any((i) => _isEnabled(i) && !_configuredPins().contains(i)))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Tooltip(
                        message: moreLabel,
                        child: Center(
                          child: _railMoreButton(context, expanded: false),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _profileButton(context),
            ),
          ],
        ),
      ),
    );
  }

  /// At least 43 logical px per icon target, even on narrow cover displays.
  /// Size is derived from the *actual pill* width rather than a fixed count.
  static int pinCapacity(double screenWidth, int moduleCount) {
    if (moduleCount < 1) {
      return 0;
    }
    final width = (screenWidth - 32).clamp(0.0, 490.0);
    final maxPins = ((width - 14 - 52) / 43).floor() - 1;
    return maxPins.clamp(1, moduleCount).toInt();
  }

  static double safeWidth(BuildContext context) {
    final media = MediaQuery.of(context);
    return media.size.width - media.viewPadding.left - media.viewPadding.right;
  }

  static int capacityForViewport(BuildContext context, int count) =>
      modeForWidth(MediaQuery.sizeOf(context).width) ==
          JStudiosLayoutMode.compact
      ? pinCapacity(safeWidth(context), count)
      : count;

  List<int> _visiblePins(BuildContext context) {
    final configured = _configuredPins();
    return configured
        .take(capacityForViewport(context, configured.length))
        .toList();
  }

  Future<void> _openMore(BuildContext context) async {
    final colors = Theme.of(context).colorScheme;
    final pinned =
        modeForWidth(MediaQuery.sizeOf(context).width) ==
            JStudiosLayoutMode.compact
        ? _visiblePins(context).toSet()
        : _configuredPins().toSet();
    // Overflow pins retain priority; the remaining enabled modules follow
    // the same ordered list as the settings page and navigation gestures.
    final remaining = <int>{
      ..._configuredPins(),
      ...?enabledIndices,
      ...List<int>.generate(titles.length, (i) => i),
    }.where((i) => _isEnabled(i) && !pinned.contains(i)).toList();
    if (remaining.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            key: const ValueKey('v082-more-floating-frame'),
            margin: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: _navigationSurface(colors),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: _outline(colors)),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                children: [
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
                    child: Text(
                      moreLabel,
                      style: Theme.of(sheetContext).textTheme.titleLarge,
                    ),
                  ),
                  for (final i in remaining)
                    Material(
                      color: Colors.transparent,
                      child: ListTile(
                        key: ValueKey('v040-more-$i'),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        leading: Icon(icons[i]),
                        title: Text(titles[i]),
                        selected: selectedIndex == i,
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          onSelect(i);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _bottomControl(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required String controlKey,
    double iconSize = 25,
  }) {
    final colors = Theme.of(context).colorScheme;

    return Expanded(
      child: Padding(
        padding: EdgeInsets.zero,
        child: Tooltip(
          message: label,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey(controlKey),
              borderRadius: BorderRadius.circular(24),
              onTap: onTap,
              child: _selectionSurface(
                context,
                selected: selected,
                opacity: .22,
                child: AnimatedContainer(
                  duration: _duration,
                  curve: Curves.easeOutCubic,
                  height: 52,
                  decoration: oled
                      ? null
                      : BoxDecoration(
                          color: selected
                              ? colors.primary.withValues(alpha: 0.17)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(24),
                        ),
                  child: PrismTint(
                    enabled: oled && selected,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                    buildGlyph: (color) =>
                        Icon(icon, size: iconSize, color: color),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomPill(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shown = _visiblePins(context);
    final pillWidth = (safeWidth(context) - 32).clamp(0.0, 490.0);
    final moreCount =
        List<int>.generate(
          titles.length,
          (i) => i,
        ).where((i) => _isEnabled(i) && !shown.contains(i)).isEmpty
        ? 0
        : 1;
    final availablePerControl =
        (pillWidth - 14 - 52) / (shown.length + moreCount);
    final iconSize = availablePerControl < 47
        ? 19.0
        : availablePerControl < 55
        ? 22.0
        : 25.0;
    final hasMore = List<int>.generate(
      titles.length,
      (i) => i,
    ).any((i) => _isEnabled(i) && !shown.contains(i));
    final isMoreSelected = hasMore && !shown.contains(selectedIndex);

    // WICHTIG:
    // Eine feste Hoehe verhindert, dass die Navigation
    // unter Android den gesamten Scaffold belegt.
    //
    // SafeArea beruecksichtigt die Systemgestenleiste.
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(
        bottom: JStudiosNavigationInsets.minimumSafeBottom,
      ),
      child: SizedBox(
        height: JStudiosNavigationInsets.pillHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 490),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(44),
                child: BackdropFilter(
                  enabled: JStudiosGlassPolicy.navigationEnabled(
                    JStudiosRenderingExperiment.of(context),
                    glassEnabled,
                    glassBlur,
                  ),
                  filter: JStudiosBlurFilters.forSigma(
                    glassEnabled ? glassBlur : 0.0,
                  ),
                  child: AnimatedContainer(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    key: const ValueKey('jstudios-bottom-pill'),
                    height: 68,
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _navigationSurface(colors)
                          .withValues(alpha: glassEnabled ? glassOpacity : 1.0),
                      borderRadius: BorderRadius.circular(34),
                      border: Border.all(color: _outline(colors)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: oled ? 0 : 0.16,
                          ),
                          blurRadius: 22,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        for (final i in shown)
                          _bottomControl(
                            context,
                            icon: icons[i],
                            label: titles[i],
                            selected: selectedIndex == i,
                            onTap: () => onSelect(i),
                            controlKey: 'v040-bottom-$i',
                            iconSize: iconSize,
                          ),
                        if (hasMore)
                          _bottomControl(
                            context,
                            icon: Icons.grid_view_rounded,
                            label: moreLabel,
                            selected: isMoreSelected,
                            onTap: () => _openMore(context),
                            controlKey: 'v040-more',
                            iconSize: iconSize,
                          ),
                        SizedBox(
                          width: 52,
                          child: Center(child: _profileButton(context)),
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
    );
  }

  static bool _inHalfOpenedPosture(BuildContext context) =>
      MediaQuery.displayFeaturesOf(context).any(
        (feature) =>
            (feature.type == DisplayFeatureType.fold ||
                feature.type == DisplayFeatureType.hinge) &&
            feature.state == DisplayFeatureState.postureHalfOpened,
      );

  @override
  Widget build(BuildContext context) {
    assert(titles.length == icons.length);
    assert(titles.length >= 6);

    return LayoutBuilder(
      builder: (context, constraints) {
        final mode = modeForWidth(constraints.maxWidth);

        final theme = _designTheme(Theme.of(context));

        return Theme(
          data: theme,
          child: Builder(
            builder: (context) {
              final compact = mode == JStudiosLayoutMode.compact;

              final captionInset = WindowsCaptionFrame.supported ? 12.0 : 0.0;
              // One real Scaffold header, including the Windows caption.
              final toolbarHeight = compact ? 68.0 : 64.0;
              final headerHeight = toolbarHeight + captionInset;
              Widget buildAppBar(bool collapsed) => WindowsCaptionFrame(
                builder: (context, dragKey, captionControls) => ColoredBox(
                  color: _surface(theme.colorScheme),
                  child: Padding(
                    padding: EdgeInsets.only(top: captionInset),
                    child: AppBar(
                      toolbarHeight: toolbarHeight,
                      centerTitle: false,
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      automaticallyImplyLeading: false,
                      leadingWidth: !compact && collapsed ? 62 : 0,
                      leading:
                          !compact &&
                              collapsed &&
                              railCollapseController != null
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
                              child: JStudiosV065GlassSurface(
                                oled: oled,
                                enabled: glassEnabled,
                                opacity: glassOpacity,
                                blur: glassBlur,
                                radius: 23,
                                child: IconButton(
                                  key: const ValueKey(
                                    'v075-b22-appbar-rail-expand',
                                  ),
                                  tooltip: openNavigationLabel,
                                  onPressed: () =>
                                      railCollapseController!.value = false,
                                  icon: const Icon(Icons.chevron_right_rounded),
                                ),
                              ),
                            )
                          : null,
                      backgroundColor: _surface(theme.colorScheme),
                      surfaceTintColor: Colors.transparent,
                      shape: Border(
                        bottom: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: oled ? 0.28 : 0.45,
                          ),
                        ),
                      ),
                      titleSpacing: compact ? 16 : 24,
                      title: Row(
                        key: dragKey,
                        mainAxisSize: dragKey == null
                            ? MainAxisSize.min
                            : MainAxisSize.max,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Flexible(
                            flex: 3,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: SkolaryWordmark(
                                key: const ValueKey(
                                  'skolary-workspace-wordmark',
                                ),
                                width: compact ? 158 : 184,
                                session: brandSession,
                                reduceMotion: reduceMotion,
                              ),
                            ),
                          ),
                          if (showDeveloperBadge) const SizedBox(width: 8),
                          if (showDeveloperBadge)
                            Flexible(
                              flex: 2,
                              child: Container(
                                key: const ValueKey('v071-version-badge'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: theme.colorScheme.outline,
                                  ),
                                ),
                                child: Text(
                                  compact && JStudiosAppVersion.pilotWeb
                                      ? JStudiosAppVersion.compactCandidate
                                      : JStudiosAppVersion.badge,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: compact ? 10 : 11,
                                    color: theme.colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      actions: [
                        ?syncBadge,
                        if (!compact &&
                            selectedIndex == 2 &&
                            calendarDaySelection != null)
                          ValueListenableBuilder<DateTime>(
                            valueListenable: calendarDaySelection!,
                            builder: (context, day, _) => Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: JStudiosV072WeekNavigation(
                                day: day,
                                language: language,
                                previousLabel: previousWeekLabel,
                                nextLabel: nextWeekLabel,
                                dateLabel: pickDateLabel,
                                onPrevious: () => calendarDaySelection!.value =
                                    day.subtract(const Duration(days: 7)),
                                onNext: () => calendarDaySelection!.value = day
                                    .add(const Duration(days: 7)),
                                onPickDate: onCalendarPickDate ?? () {},
                              ),
                            ),
                          )
                        else if (!compact) ...[
                          Padding(
                            padding: const EdgeInsets.only(right: 18),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: mode == JStudiosLayoutMode.medium
                                    ? 150
                                    : 240,
                              ),
                              child: Chip(
                                avatar: Icon(
                                  icons[selectedIndex],
                                  size: 17,
                                  color: theme.colorScheme.primary,
                                ),
                                label: Text(
                                  titles[selectedIndex],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ],
                        ?captionControls,
                      ],
                    ),
                  ),
                ),
              );
              return Scaffold(
                appBar: compact || railCollapseController == null
                    ? PreferredSize(
                        preferredSize: Size.fromHeight(headerHeight),
                        child: buildAppBar(false),
                      )
                    : PreferredSize(
                        preferredSize: Size.fromHeight(headerHeight),
                        child: ValueListenableBuilder<bool>(
                          valueListenable: railCollapseController!,
                          builder: (context, collapsed, _) =>
                              buildAppBar(collapsed),
                        ),
                      ),
                // The compact content paints all the way behind the FAB.
                // A bottom Padding on the entire body produced a 92dp solid
                // OLED rectangle and defeated the floating glass effect.
                // Individual scroll views provide their own final-item inset.
                body: mode == JStudiosLayoutMode.compact
                    ? ColoredBox(
                        color: _surface(theme.colorScheme),
                        child: JStudiosNavigationInsets(
                          bottom: JStudiosNavigationInsets.compactClearance(
                            context,
                          ),
                          child: content,
                        ),
                      )
                    : JStudiosV071NavigationCanvas(
                        collapseForCalendar:
                            selectedIndex == 2 || _inHalfOpenedPosture(context),
                        dockWidth: mode == JStudiosLayoutMode.expanded
                            ? 268
                            : 102,
                        reduceMotion: reduceMotion,
                        collapseController: railCollapseController,
                        activeDestination: selectedIndex,
                        content: ColoredBox(
                          color: _surface(theme.colorScheme),
                          child: content,
                        ),
                        railBuilder: (collapsed, onCollapse) =>
                            JStudiosV065FloatingRail(
                              collapsed: collapsed,
                              language: language,
                              glassEnabled: glassEnabled,
                              glassOpacity: glassOpacity,
                              glassBlur: glassBlur,
                              oled: oled,
                              reduceMotion: reduceMotion,
                              collapseForCalendar:
                                  selectedIndex == 2 ||
                                  _inHalfOpenedPosture(context),
                              onCollapsedChanged: onCollapse,
                              child: mode == JStudiosLayoutMode.expanded
                                  ? _desktopSidebar(context)
                                  : _rail(context),
                            ),
                      ),
                floatingActionButtonLocation:
                    FloatingActionButtonLocation.centerFloat,
                floatingActionButton: compact
                    ? Transform.translate(
                        offset: const Offset(
                          0,
                          JStudiosNavigationInsets.pillTranslation,
                        ),
                        // The Pill keeps its proven geometry; color and active
                        // icon now use the exact same OLED tokens as the app.
                        child: _bottomPill(context),
                      )
                    : null,
              );
            },
          ),
        );
      },
    );
  }
}

/// The collapsed dock is an overlay, not a permanent empty sidebar.
/// Its translucent glass handle floats above the FULL content rectangle.
class JStudiosV071NavigationCanvas extends StatefulWidget {
  const JStudiosV071NavigationCanvas({
    super.key,
    required this.content,
    required this.railBuilder,
    required this.dockWidth,
    required this.collapseForCalendar,
    required this.reduceMotion,
    this.collapseController,
    this.activeDestination = -1,
  });
  final Widget content;
  final Widget Function(bool, ValueChanged<bool>) railBuilder;
  final double dockWidth;
  final bool collapseForCalendar;
  final bool reduceMotion;
  final ValueNotifier<bool>? collapseController;
  final int activeDestination;

  @override
  State<JStudiosV071NavigationCanvas> createState() =>
      _JStudiosV071NavigationCanvasState();
}

class _JStudiosV071NavigationCanvasState
    extends State<JStudiosV071NavigationCanvas> {
  late bool _collapsed;
  bool _previousManualCollapsed = false;

  void _syncControllerAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = widget.collapseController;
      if (controller != null && controller.value != _collapsed) {
        controller.value = _collapsed;
      }
    });
  }

  void _readController() {
    final controller = widget.collapseController;
    if (controller != null && _collapsed != controller.value) {
      setState(() => _collapsed = controller.value);
    }
  }

  @override
  void initState() {
    super.initState();
    _collapsed = widget.collapseForCalendar;
    widget.collapseController?.addListener(_readController);
    _syncControllerAfterFrame();
  }

  @override
  void didUpdateWidget(covariant JStudiosV071NavigationCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.collapseController != oldWidget.collapseController) {
      oldWidget.collapseController?.removeListener(_readController);
      widget.collapseController?.addListener(_readController);
    }
    if (widget.collapseForCalendar != oldWidget.collapseForCalendar) {
      if (widget.collapseForCalendar) {
        _previousManualCollapsed = _collapsed;
        _collapsed = true;
      } else {
        _collapsed = _previousManualCollapsed;
      }
    } else if (widget.collapseForCalendar &&
        widget.activeDestination != oldWidget.activeDestination) {
      // A manually opened rail is a temporary overlay during Book posture.
      // Close it automatically after a module is selected.
      _collapsed = true;
    }
    _syncControllerAfterFrame();
  }

  @override
  void dispose() {
    widget.collapseController?.removeListener(_readController);
    super.dispose();
  }

  void _setCollapsed(bool collapsed) {
    if (!mounted || collapsed == _collapsed) return;
    setState(() => _collapsed = collapsed);
    final controller = widget.collapseController;
    if (controller != null && controller.value != collapsed) {
      controller.value = collapsed;
    }
  }

  // Compile-time escape hatch: the SAME b23 sources can be rebuilt with
  // -RailAnimation Disabled. This changes motion only, never Book geometry.
  static const bool _railMotionEnabled = bool.fromEnvironment(
    'JSTUDIOS_RAIL_OVERLAY_ANIMATION',
    defaultValue: true,
  );

  @override
  Widget build(BuildContext context) {
    final animate =
        _railMotionEnabled &&
        !widget.reduceMotion &&
        !MediaQuery.disableAnimationsOf(context);
    final motionDuration = animate
        ? const Duration(milliseconds: 210)
        : Duration.zero;
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedPadding(
          key: const ValueKey('v071-full-width-workspace'),
          duration:
              widget.reduceMotion || MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeInOutCubic,
          // Collapsed navigation lives in the EXISTING AppBar. No global 76dp
          // black spacer and no overlay on module headings or the timetable.
          padding: EdgeInsets.only(
            left:
                _collapsed ||
                    (widget.collapseController != null &&
                        widget.collapseForCalendar)
                ? 0
                : widget.dockWidth,
          ),
          child: widget.content,
        ),
        // Only the controlled rail is animated. Keep the expanded rail mounted
        // while hidden so its opacity/translation can reverse smoothly.
        // It does not reserve layout width or intercept taps while collapsed.
        if (widget.collapseController != null)
          Positioned(
            top: 0,
            bottom: 0,
            left: 0,
            child: IgnorePointer(
              ignoring: _collapsed,
              child: AnimatedSlide(
                key: const ValueKey('v075-b23-rail-slide'),
                duration: motionDuration,
                curve: Curves.easeOutCubic,
                offset: _collapsed ? const Offset(-0.12, 0) : Offset.zero,
                child: AnimatedOpacity(
                  key: const ValueKey('v075-b23-rail-opacity'),
                  duration: motionDuration,
                  curve: Curves.easeOutCubic,
                  opacity: _collapsed ? 0.0 : 1.0,
                  child: widget.railBuilder(false, _setCollapsed),
                ),
              ),
            ),
          )
        else
          Positioned(
            top: 0,
            bottom: 0,
            left: 0,
            child: widget.railBuilder(_collapsed, _setCollapsed),
          ),
      ],
    );
  }
}
