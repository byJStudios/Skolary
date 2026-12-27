import '../../shared/design/workspace_header.dart';
import 'flex_settings.dart';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/navigation_insets.dart';

import '../../shared/layout/flex_mode.dart';

/// v0.4.9.1: A stationary table of contents with continuous settings scrolling.
/// On compact and half-folded screens there is only one scrollable column.
/// The legacy unbounded layout remains available for older embedding code.
class JStudiosV042SettingsLayout extends StatefulWidget {
  const JStudiosV042SettingsLayout({
    super.key,
    required this.sections,
    required this.labels,
    required this.icons,
    required this.oled,
  }) : assert(sections.length > 0),
       assert(sections.length == labels.length),
       assert(sections.length == icons.length);

  final List<Widget> sections;
  final List<String> labels;
  final List<IconData> icons;
  final bool oled;

  @override
  State<JStudiosV042SettingsLayout> createState() =>
      _JStudiosV042SettingsLayoutState();
}

class _JStudiosV042SettingsLayoutState
    extends State<JStudiosV042SettingsLayout> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _rightViewportKey = GlobalKey(
    debugLabel: 'settings-viewport',
  );
  late List<GlobalKey> _sectionKeys;

  // The legacy, unbounded widget test starts in "Appearance".
  // For the bounded, continuous layout the actual first section is selected
  // by a post-frame position measurement.
  int _selected = 1;
  bool _updateScheduled = false;
  bool _continuousInitialized = false;

  // While animateTo() is moving to a category selected from the sidebar,
  // automatic scroll tracking must not overwrite the user's selection.
  bool _programmaticScroll = false;
  int _scrollRequest = 0;

  @override
  void initState() {
    super.initState();
    _sectionKeys = List<GlobalKey>.generate(
      widget.sections.length,
      (index) => GlobalKey(debugLabel: 'settings-section-$index'),
    );
    _scroll.addListener(_scheduleSelectionUpdate);
  }

  @override
  void didUpdateWidget(covariant JStudiosV042SettingsLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sections.length != widget.sections.length) {
      final previousKeys = _sectionKeys;
      _sectionKeys = List<GlobalKey>.generate(
        widget.sections.length,
        (index) => index < previousKeys.length
            ? previousKeys[index]
            : GlobalKey(debugLabel: 'settings-section-$index'),
      );
      if (_selected >= widget.sections.length) {
        _selected = widget.sections.length - 1;
      }
      _scrollRequest++;
      _programmaticScroll = false;
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_scheduleSelectionUpdate);
    _scroll.dispose();
    super.dispose();
  }

  void _scheduleSelectionUpdate() {
    if (_programmaticScroll || _updateScheduled || !mounted) return;
    _updateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      // A previously queued frame may fire *during* an animateTo() call.
      if (_programmaticScroll || !mounted || !_scroll.hasClients) return;
      final viewport = _rightViewportKey.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return;

      var next = 0;
      for (var index = 0; index < _sectionKeys.length; index++) {
        final box = _sectionKeys[index].currentContext?.findRenderObject();
        if (box is! RenderBox || !box.hasSize) continue;
        final y = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (y <= 50) next = index;
      }
      if (_scroll.position.extentAfter < 8) {
        next = _sectionKeys.length - 1;
      }
      if (next != _selected) setState(() => _selected = next);
    });
  }

  void _finishProgrammaticScroll(int request) {
    // An old animateTo() completes when a newer tap or a finger drag
    // interrupts it. Only the currently active request may unlock tracking.
    if (!mounted || request != _scrollRequest) return;
    _programmaticScroll = false;
    _scheduleSelectionUpdate();
  }

  bool _handleScrollStart(ScrollStartNotification notification) {
    if (notification.depth == 0 &&
        notification.dragDetails != null &&
        _programmaticScroll) {
      // A genuine touch drag takes priority over the automated jump.
      _scrollRequest++;
      _programmaticScroll = false;
      _scheduleSelectionUpdate();
    }
    return false; // Do not consume scroll notifications.
  }

  void _selectCategory(int index, {required bool continuous}) {
    // Highlight immediately. The lock below protects this from the scroll
    // listener until the corresponding navigation animation has completed.
    if (_selected != index) setState(() => _selected = index);
    if (!continuous || !_scroll.hasClients) return;

    final viewport = _rightViewportKey.currentContext?.findRenderObject();
    final target = _sectionKeys[index].currentContext?.findRenderObject();
    if (viewport is! RenderBox ||
        target is! RenderBox ||
        !viewport.hasSize ||
        !target.hasSize) {
      return;
    }

    final currentY = target.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final desired = (_scroll.offset + currentY - 12)
        .clamp(0.0, _scroll.position.maxScrollExtent)
        .toDouble();
    final request = ++_scrollRequest;
    _programmaticScroll = true;

    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(desired);
      _finishProgrammaticScroll(request);
    } else {
      _scroll
          .animateTo(
            desired,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOutCubic,
          )
          .whenComplete(() => _finishProgrammaticScroll(request));
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final features = MediaQuery.of(context).displayFeatures;
        final halfOpen =
            JStudiosV046Posture.detect(features) != JStudiosFlexPosture.normal;
        final bounded =
            constraints.hasBoundedHeight && constraints.maxHeight.isFinite;
        final wide = constraints.maxWidth >= 550 && !halfOpen;
        final bottomClearance = JStudiosNavigationInsets.bottomOf(context);

        final intro = context
            .dependOnInheritedWidgetOfExactType<SettingsIntro>();
        Widget viewport(Widget Function(double) builder) =>
            intro == null ? builder(0) : HeaderViewport(builder: builder);
        if (!wide) {
          // This is the single-column view used by the cover display and by
          // the lower Flex panel. If an old parent already scrolls, return a
          // Column instead of nesting an unbounded ListView inside it.
          final children = <Widget>[
            ?intro?.heading,
            for (var i = 0; i < widget.sections.length; i++) ...[
              if (i > 0) const SizedBox(height: 16),
              widget.sections[i],
            ],
          ];
          if (!bounded) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            );
          }
          // There are only eight finite sections. Keep their state mounted:
          // lazily recreating a signature/sync section can change its measured
          // height while scrolling back from About and cause visible jumps.
          return KeyedSubtree(
            key: const PageStorageKey('v0491-settings-position'),
            child: viewport(
              (top) => SingleChildScrollView(
                key: const ValueKey('v0491-settings-compact-scroll'),
                controller: _scroll,
                primary: false,
                padding: EdgeInsets.only(
                  top: top,
                  bottom: math.max(30.0, bottomClearance),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          );
        }

        if (!bounded) {
          // Backward-compatible mode for callers wrapping the whole settings
          // layout in a SingleChildScrollView (including the v0.4.2 tests).
          return _legacyWide(context, constraints.maxWidth);
        }

        if (!_continuousInitialized) {
          _continuousInitialized = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_selected != 0) setState(() => _selected = 0);
            _scheduleSelectionUpdate();
          });
        }

        final width = constraints.maxWidth;
        // Reserve space for the longest unbreakable word, not the full
        // translated phrase. Keep the content pane usable at Fold widths.
        final style = const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          height: 1.2,
        );
        var longest = 0.0;
        for (final label in widget.labels) {
          for (final word in label.split(RegExp(r'\s+'))) {
            final painter = TextPainter(
              text: TextSpan(text: word, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            longest = math.max(longest, painter.width);
            painter.dispose();
          }
        }
        final categoryWidth = math
            .max(width * .29, longest + 76)
            .clamp(178.0, math.max(178.0, math.min(300.0, width * .40)))
            .toDouble();
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              key: const ValueKey('v0491-fixed-categories'),
              width: categoryWidth,
              child: _sidebar(context, continuous: true),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: SizedBox.expand(
                key: _rightViewportKey,
                child: NotificationListener<ScrollStartNotification>(
                  onNotification: _handleScrollStart,
                  child: KeyedSubtree(
                    key: const PageStorageKey('v0491-settings-position'),
                    child: viewport(
                      (top) => SingleChildScrollView(
                        key: const ValueKey('v0491-settings-scroll'),
                        controller: _scroll,
                        padding: EdgeInsets.only(top: top),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ?intro?.heading,
                            for (
                              var i = 0;
                              i < widget.sections.length;
                              i++
                            ) ...[
                              if (i > 0) const SizedBox(height: 16),
                              KeyedSubtree(
                                key: _sectionKeys[i],
                                child: widget.sections[i],
                              ),
                            ],
                            SizedBox(height: math.max(32.0, bottomClearance)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _legacyWide(BuildContext context, double width) {
    final categoryWidth = width < 740 ? 178.0 : 220.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: categoryWidth,
          child: _sidebar(context, continuous: false),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 170),
            child: KeyedSubtree(
              key: ValueKey<int>(_selected),
              child: widget.sections[_selected],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sidebar(BuildContext context, {required bool continuous}) {
    final colors = Theme.of(context).colorScheme;
    final sideSurface = widget.oled ? Colors.black : colors.surfaceContainerLow;
    final outline = widget.oled
        ? const Color(0xFF30313A)
        : colors.outlineVariant.withValues(alpha: 0.30);
    return Material(
      color: sideSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.fromLTRB(
          9,
          9,
          9,
          math.max(9.0, JStudiosNavigationInsets.bottomOf(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < widget.labels.length; i++)
              _category(context, i, continuous: continuous),
          ],
        ),
      ),
    );
  }

  Widget _category(
    BuildContext context,
    int index, {
    required bool continuous,
  }) {
    final colors = Theme.of(context).colorScheme;
    final active = _selected == index;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: AnimatedContainer(
        key: active ? ValueKey<String>('v0491-active-category-$index') : null,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: active
              ? colors.primary.withValues(alpha: widget.oled ? 0.16 : 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: ValueKey<String>('v042-category-$index'),
            onTap: () => _selectCategory(index, continuous: continuous),
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 13),
              child: Row(
                children: [
                  Icon(
                    widget.icons[index],
                    size: 21,
                    color: active ? colors.primary : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Tooltip(
                      message: widget.labels[index],
                      child: LayoutBuilder(
                        builder: (context, c) {
                          final style = TextStyle(
                            color: active ? colors.primary : colors.onSurface,
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                          );
                          final painter = TextPainter(
                            textDirection: Directionality.of(context),
                            textScaler: MediaQuery.textScalerOf(context),
                            maxLines: 1,
                          );
                          final lines = <String>[];
                          var line = '';
                          for (final word in widget.labels[index].split(
                            RegExp(r'\s+'),
                          )) {
                            final candidate = line.isEmpty
                                ? word
                                : '$line $word';
                            painter.text = TextSpan(
                              text: candidate,
                              style: style,
                            );
                            painter.layout();
                            if (line.isNotEmpty && painter.width > c.maxWidth) {
                              lines.add(line);
                              line = word;
                            } else {
                              line = candidate;
                            }
                          }
                          if (line.isNotEmpty) lines.add(line);
                          painter.dispose();
                          return Text(
                            lines.join('\n'),
                            semanticsLabel: widget.labels[index],
                            style: style,
                            softWrap: false,
                            maxLines: lines.length,
                            overflow: TextOverflow.ellipsis,
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
