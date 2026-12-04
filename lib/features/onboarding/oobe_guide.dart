import 'package:material_ui/material_ui.dart';

import '../../core/oobe_strings.dart';
import '../../core/oobe_preferences.dart';
import '../../shared/design/color_pairs.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/design/glass_design_gallery.dart';
import '../../shared/design/prism_sweep.dart';
import '../../shared/design/prism_surface.dart';

import 'first_run_frame.dart';
import 'first_run_split.dart';
import 'setup_visibility.dart';
import '../../shared/widgets/skolary_wordmark.dart';

/// Fullscreen, optional setup. No school repository or sync dependency.
/// Only the explicit finish result may change persisted appearance.
class OobeGuide extends StatefulWidget {
  const OobeGuide({
    super.key,
    required this.language,
    this.initialPreset = 0,
    this.reduceMotion = false,
    this.setupMode = false,
    this.legalGate = false,
    this.previewOnly = false,
    this.appearanceOnly = false,
    this.appearanceBusy = false,
    this.initialChoice,
    this.onAppearanceComplete,
    this.onAppearanceBack,
  });
  final String language;
  final int initialPreset;
  final bool reduceMotion, setupMode, legalGate, previewOnly, appearanceOnly;
  final bool appearanceBusy;
  final OobeChoice? initialChoice;
  final ValueChanged<OobeChoice>? onAppearanceComplete;
  final VoidCallback? onAppearanceBack;
  static Future<void> open(
    BuildContext context, {
    required String language,
    required int initialPreset,
    required bool reduceMotion,
  }) async {
    await SetupVisibilityScope.during(
      context,
      () => Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => SkolaryWordmarkScope.carry(
            context,
            OobeGuide(
              language: language,
              initialPreset: initialPreset,
              reduceMotion: reduceMotion,
            ),
          ),
        ),
      ),
    );
  }

  static Future<OobeChoice?> openSetup(
    BuildContext context, {
    required String language,
    required bool reduceMotion,
    bool legalGate = false,
    bool previewOnly = false,
    OobeChoice? initialChoice,
  }) => SetupVisibilityScope.during(
    context,
    () => Navigator.of(context, rootNavigator: true).push<OobeChoice>(
      firstRunPhaseRoute<OobeChoice>(
        builder: (_) => SkolaryWordmarkScope.carry(
          context,
          OobeGuide(
            language: language,
            reduceMotion: reduceMotion,
            setupMode: true,
            legalGate: legalGate,
            previewOnly: previewOnly,
            initialChoice: initialChoice,
          ),
        ),
      ),
    ),
  );
  @override
  State<OobeGuide> createState() => _OobeGuideState();
}

class _OobeGuideState extends State<OobeGuide> {
  int _step = 0;
  late int _preset;
  bool _designSelected = false;
  final _scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    if (widget.setupMode) _step = widget.initialChoice == null ? 1 : 2;
    if (widget.appearanceOnly) _step = 1;
    _designSelected = widget.initialChoice?.preset != null;
    _preset = (widget.initialChoice?.preset ?? widget.initialPreset).clamp(
      0,
      JStudiosV075ColorPair.presets.length - 1,
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(int step) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _step = step);
  }

  void _finish({bool skip = false}) {
    if (widget.appearanceOnly) {
      widget.onAppearanceComplete!(
        OobeChoice(preset: !skip && _designSelected ? _preset : null),
      );
      return;
    }
    Navigator.pop(
      context,
      widget.setupMode
          ? OobeChoice(
              preset: !widget.previewOnly && !skip && _designSelected
                  ? _preset
                  : null,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = OobeStrings(widget.language);
    const titles = [
      OobeMessage.welcome,
      OobeMessage.appearance,
      OobeMessage.data,
      OobeMessage.ready,
    ];
    const bodies = [
      OobeMessage.welcomeBody,
      OobeMessage.appearanceBody,
      OobeMessage.dataBody,
      OobeMessage.readyBody,
    ];
    final p = JStudiosV075ColorPair.presets[_preset];
    final palette = JStudiosV073GlassTheme(
      base: p.glass,
      accent: p.accent,
      reflectance: p.reflectance,
      edge: p.edge,
      surface: p.surface,
    );
    final reduced =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    final theme = firstRunTheme(palette);
    Widget preview({double? maxSampleHeight}) => PrismDesignPreview(
      key: const ValueKey('oobe-preview'),
      palette: palette,
      name: p.name,
      language: widget.language,
      reduceMotion: reduced,
      maxSampleHeight: maxSampleHeight,
      isolateStaticSample: true,
    );
    final gallery = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassDesignGallery(
          selected: _preset,
          reduceMotion: reduced,
          keyPrefix: 'oobe-preset',
          onSelect: (i) {
            if (widget.appearanceBusy) return;
            setState(() {
              _preset = i;
              _designSelected = true;
            });
          },
        ),
      ],
    );
    final header = FirstRunHeader(
      language: widget.language,
      reduceMotion: reduced,
      step: widget.appearanceOnly
          ? 2
          : widget.setupMode
          ? _step + (widget.legalGate ? 3 : 2)
          : _step + 1,
      total: widget.setupMode ? (widget.legalGate ? 6 : 5) : titles.length,
    );
    final introduction = FirstRunEntrance(
      key: ValueKey('oobe-intro-$_step'),
      reduceMotion: reduced,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              widget.setupMode && _step == 1
                  ? OobeMessage.makeItYours
                  : widget.setupMode && _step == 2
                  ? OobeMessage.discover
                  : titles[_step],
            ),
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),

          Text(
            t(
              widget.setupMode && !widget.previewOnly && _step == 1
                  ? OobeMessage.setupAppearanceBody
                  : bodies[_step],
            ),
            style: const TextStyle(color: Colors.white70, fontSize: 16),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
    Widget actions(bool narrow) {
      final buttons = <Widget>[
        TextButton(
          key: const ValueKey('oobe-close'),
          onPressed: widget.appearanceBusy ? null : () => _finish(skip: true),
          child: Text(
            t(
              widget.appearanceOnly
                  ? OobeMessage.skipAppearance
                  : OobeMessage.skip,
            ),
          ),
        ),
        if (widget.appearanceOnly && widget.onAppearanceBack != null)
          OutlinedButton(
            key: const ValueKey('oobe-back'),
            onPressed: widget.appearanceBusy ? null : widget.onAppearanceBack,
            child: Text(t(OobeMessage.back)),
          ),
        if (!widget.appearanceOnly &&
            _step >
                (widget.initialChoice != null
                    ? 2
                    : widget.setupMode
                    ? 1
                    : 0))
          OutlinedButton(
            key: const ValueKey('oobe-back'),
            onPressed: () => _go(_step - 1),
            child: Text(t(OobeMessage.back)),
          ),
        FilledButton(
          key: const ValueKey('oobe-next'),
          onPressed: widget.appearanceBusy
              ? null
              : () => widget.appearanceOnly || _step == titles.length - 1
                    ? _finish()
                    : _go(_step + 1),
          child: Text(
            t(
              _step == titles.length - 1
                  ? OobeMessage.finish
                  : OobeMessage.next,
            ),
          ),
        ),
      ];
      return LayoutBuilder(
        builder: (context, c) {
          Widget row(List<Widget> children) => Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: narrow ? 2 : 4,
            children: children,
          );
          // On a narrow right pane, keep Back and Next together rather
          // than leaving the primary action alone on a second row.
          return row(
            buttons.length == 3
                ? [buttons.first, row(buttons.sublist(1))]
                : buttons,
          );
        },
      );
    }

    Widget scroll(Widget child) => SingleChildScrollView(
      key: const ValueKey('oobe-body-scroll'),
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 16),
      child: child,
    );
    Widget selection() => scroll(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [introduction, gallery],
      ),
    );
    Widget boundedPreview(double width) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: preview(),
      ),
    );
    Widget discoveryText() => Text(
      t(OobeMessage.welcomeBody),
      style: const TextStyle(color: Colors.white70, fontSize: 16),
    );
    Widget phaseVisual() {
      if (widget.setupMode && _step == 3) {
        return Column(
          children: [
            Icon(Icons.check_circle_outline, size: 72, color: p.accent),
            const SizedBox(height: 12),
            if (_designSelected || widget.initialChoice?.preset != null)
              boundedPreview(480),
          ],
        );
      }
      if (_step == 0 || _step == 3 || (widget.setupMode && _step == 2)) {
        return boundedPreview(480);
      }
      return Center(
        child: Icon(Icons.shield_outlined, size: 110, color: p.accent),
      );
    }

    Widget flatBody(bool wide) => LayoutBuilder(
      builder: (context, body) {
        if (_step == 1) {
          if (body.maxHeight >= 260 && wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 4,
                  child: boundedPreview((body.maxHeight - 80) * 1.75),
                ),
                const SizedBox(width: 24),
                Expanded(flex: 5, child: selection()),
              ],
            );
          }
          if (body.maxHeight >= 230) {
            return Column(
              children: [
                preview(
                  maxSampleHeight: (body.maxHeight * .34 - 54).clamp(
                    54.0,
                    220.0,
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(child: selection()),
              ],
            );
          }
          return scroll(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                introduction,
                boundedPreview(360),
                const SizedBox(height: 12),
                gallery,
              ],
            ),
          );
        }
        return scroll(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              introduction,
              if (widget.setupMode && _step == 2) ...[
                discoveryText(),
                const SizedBox(height: 20),
              ],
              phaseVisual(),
            ],
          ),
        );
      },
    );
    return FirstRunFrameProbe(
      child: Theme(
        data: theme,
        child: PrismPaletteHost(
          palette: palette,
          // The local preview owns the diagonal sweep. Avoid a concurrent
          // full-viewport paint timeline during onboarding.
          enabled: false,
          reduceMotion: reduced,
          child: Scaffold(
            key: const ValueKey('oobe-fullscreen'),
            body: SafeArea(
              minimum: const EdgeInsets.only(bottom: 12),
              child: FirstRunSplit(
                initialOrigin: Offset(
                  MediaQuery.paddingOf(context).left,
                  MediaQuery.paddingOf(context).top,
                ),
                information: FirstRunInformation(
                  header: header,
                  body: _step == 1
                      ? preview(maxSampleHeight: 240)
                      : phaseVisual(),
                ),
                controls: LayoutBuilder(
                  builder: (context, pane) {
                    final body = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        introduction,
                        if (_step == 1) gallery,
                        if (widget.setupMode && _step == 2) discoveryText(),
                      ],
                    );
                    if (pane.maxHeight < 250) {
                      return scroll(Column(children: [body, actions(true)]));
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _step == 1
                              ? scroll(body)
                              : FirstRunPaneBody(
                                  controller: _scroll,
                                  child: body,
                                ),
                        ),
                        const SizedBox(height: 8),
                        actions(pane.maxWidth <= 360),
                      ],
                    );
                  },
                ),
                fallback: LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 780;
                    final narrow = c.maxWidth <= 360;
                    final pad = wide
                        ? 32.0
                        : narrow
                        ? 12.0
                        : 16.0;
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1300),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: pad,
                            vertical: narrow ? 8 : 12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              header,
                              SizedBox(height: narrow ? 8 : 20),
                              Expanded(child: flatBody(wide)),
                              const SizedBox(height: 12),
                              actions(narrow),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
