import 'package:material_ui/material_ui.dart';

import '../../core/legal_acceptance.dart';
import '../../core/legal_strings.dart';
import '../profile/analytics_choice_dialog.dart';
import 'first_run_frame.dart';
import 'setup_visibility.dart';
import '../../shared/widgets/skolary_wordmark.dart';
import '../../shared/design/glass_theme.dart';

/// Explicit acceptance prompt. Only returns an intent; never stores a
/// receipt or starts sign-in, synchronization or migration. The caller must
/// bind the result to the verified session and bundle.
class LegalAcceptanceDialog extends StatefulWidget {
  const LegalAcceptanceDialog({
    super.key,
    required this.bundle,
    required this.language,
    this.fullscreen = false,
    this.previewOnly = false,
    this.analyticsChoiceAvailable = false,
    this.analyticsInitial,
    this.palette,
    this.step = 3,
  });

  final LegalDocumentBundle bundle;
  final String language;
  final bool fullscreen, previewOnly, analyticsChoiceAvailable;
  final bool? analyticsInitial;
  final JStudiosV073GlassTheme? palette;
  final int step;

  static Future<LegalAcceptanceIntent?> open(
    BuildContext context, {
    required LegalDocumentBundle bundle,
    required String language,
    bool fullscreen = false,
    bool previewOnly = false,
    bool analyticsChoiceAvailable = false,
    bool? analyticsInitial,
    ThemeData? appearanceTheme,
    JStudiosV073GlassTheme? palette,
    int step = 3,
  }) => SetupVisibilityScope.during(
    context,
    () => fullscreen
        ? Navigator.of(
            context,
            rootNavigator: true,
          ).push<LegalAcceptanceIntent>(
            firstRunPhaseRoute<LegalAcceptanceIntent>(
              builder: (_) => SkolaryWordmarkScope.carry(
                context,
                LegalAcceptanceDialog(
                  bundle: bundle,
                  language: language,
                  fullscreen: true,
                  previewOnly: previewOnly,
                  analyticsChoiceAvailable: analyticsChoiceAvailable,
                  analyticsInitial: analyticsInitial,
                  palette: palette,
                  step: step,
                ),
              ),
            ),
          )
        : showDialog<LegalAcceptanceIntent>(
            context: context,
            barrierDismissible: false,
            builder: (_) {
              final prompt = SkolaryWordmarkScope.carry(
                context,
                LegalAcceptanceDialog(
                  bundle: bundle,
                  language: language,
                  previewOnly: previewOnly,
                  analyticsChoiceAvailable: analyticsChoiceAvailable,
                  analyticsInitial: analyticsInitial,
                  palette: palette,
                  step: step,
                ),
              );
              return appearanceTheme == null
                  ? prompt
                  : Theme(data: appearanceTheme, child: prompt);
            },
          ),
  );

  @override
  State<LegalAcceptanceDialog> createState() => _LegalAcceptanceDialogState();
}

class _LegalAcceptanceDialogState extends State<LegalAcceptanceDialog> {
  final _confirmed = <LegalDocumentKind>{};
  bool? _analyticsChoice;
  bool? get _effectiveAnalytics => _analyticsChoice ?? widget.analyticsInitial;

  @override
  void didUpdateWidget(covariant LegalAcceptanceDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bundle.fingerprint != widget.bundle.fingerprint ||
        oldWidget.language != widget.language ||
        oldWidget.previewOnly != widget.previewOnly) {
      _confirmed.clear();
      _analyticsChoice = null;
    }
  }

  Future<void> _open(LegalDocument document) async {
    final fingerprint = widget.bundle.fingerprint;
    final language = widget.language;
    final previewOnly = widget.previewOnly;
    // Reopening a document lets the user withdraw their draft confirmation.
    // Cancellation never creates a new confirmation.
    setState(() => _confirmed.remove(document.kind));
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) {
        final reader = _LegalDocumentConfirmation(
          document: document,
          language: language,
        );
        if (!widget.fullscreen && widget.palette == null) return reader;
        return Theme(
          data: firstRunTheme(
            widget.palette ?? JStudiosV073GlassTheme.of(context),
          ),
          child: reader,
        );
      },
    );
    if (!mounted ||
        widget.bundle.fingerprint != fingerprint ||
        widget.language != language ||
        widget.previewOnly != previewOnly ||
        confirmed != true) {
      return;
    }
    setState(() => _confirmed.add(document.kind));
  }

  @override
  Widget build(BuildContext context) {
    final t = LegalStrings(widget.language);
    Widget documentButton(LegalDocument document) {
      final terms = document.kind == LegalDocumentKind.terms;
      final confirmed = _confirmed.contains(document.kind);
      return OutlinedButton(
        key: ValueKey(terms ? 'legal-open-terms' : 'legal-open-privacy'),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        onPressed: () => _open(document),
        child: Row(
          children: [
            Icon(terms ? Icons.description_outlined : Icons.shield_outlined),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t(terms ? LegalMessage.terms : LegalMessage.privacy)),
                  const SizedBox(height: 4),
                  Builder(
                    builder: (context) => Text(
                      t(
                        confirmed
                            ? LegalMessage.confirmed
                            : LegalMessage.pending,
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TweenAnimationBuilder<double>(
              key: ValueKey(confirmed),
              tween: Tween(begin: .85, end: 1),
              duration:
                  MediaQuery.disableAnimationsOf(context) ||
                      (SkolaryWordmarkScope.of(context)?.reduceMotion ?? false)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (context, amount, child) =>
                  Transform.scale(scale: amount, child: child),
              child: Icon(
                confirmed ? Icons.check_circle_outline : Icons.chevron_right,
                key: ValueKey(
                  terms ? 'legal-terms-status' : 'legal-privacy-status',
                ),
              ),
            ),
          ],
        ),
      );
    }

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t(LegalMessage.reviewBoth)),
        const SizedBox(height: 20),
        documentButton(widget.bundle.terms),
        const SizedBox(height: 12),
        documentButton(widget.bundle.privacy),
        if (widget.analyticsChoiceAvailable) ...[
          const SizedBox(height: 12),
          OutlinedButton(
            key: const ValueKey('legal-open-analytics'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            onPressed: () async {
              final result = await AnalyticsDisclosure.select(
                context,
                widget.language,
                current: _effectiveAnalytics,
                allowEnable: widget.analyticsInitial != null,
              );
              if (mounted && result != null) {
                setState(() => _analyticsChoice = result);
              }
            },
            child: Row(
              children: [
                const Icon(Icons.bar_chart_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(AnalyticsChoiceDialog.label(widget.language)),
                      Text(
                        AnalyticsChoiceDialog.statusLabel(
                          widget.language,
                          _effectiveAnalytics,
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Icon(
                  _effectiveAnalytics == true
                      ? Icons.check_circle_outline
                      : Icons.chevron_right,
                ),
              ],
            ),
          ),
        ],
      ],
    );
    final actions = <Widget>[
      TextButton(
        key: const ValueKey('legal-decline'),
        onPressed: () => Navigator.pop(context),
        child: Text(t(LegalMessage.decline)),
      ),
      FilledButton(
        key: const ValueKey('legal-accept'),
        onPressed: _confirmed.containsAll(LegalDocumentKind.values)
            ? () => Navigator.pop(
                context,
                LegalAcceptanceIntent(
                  bundleFingerprint: widget.bundle.fingerprint,
                  uiLanguage: widget.language,
                  termsAccepted: true,
                  privacyAcknowledged: true,
                  analyticsChoice:
                      widget.previewOnly ||
                          _analyticsChoice == widget.analyticsInitial
                      ? null
                      : _analyticsChoice,
                ),
              )
            : null,
        child: Text(t(LegalMessage.proceed)),
      ),
    ];

    if (widget.fullscreen) {
      return FirstRunFrame(
        information: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              Icons.verified_user_outlined,
              size: 72,
              color:
                  (widget.palette ?? JStudiosV073GlassTheme.of(context)).accent,
            ),
            const SizedBox(height: 24),
            for (final kind in LegalDocumentKind.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      _confirmed.contains(kind)
                          ? Icons.check_circle_outline
                          : Icons.radio_button_unchecked,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        t(
                          kind == LegalDocumentKind.terms
                              ? LegalMessage.terms
                              : LegalMessage.privacy,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        language: widget.language,
        step: widget.step,
        palette: widget.palette,
        total: 6,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t(LegalMessage.title),
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            content,
          ],
        ),
        actions: actions,
      );
    }
    return AlertDialog(
      scrollable: true,
      title: Text(t(LegalMessage.title)),
      content: SizedBox(width: 480, child: content),
      actions: actions,
    );
  }
}

/// Document-specific draft confirmation. The scroll area is separate from
/// the pinned acceptance controls. No receipt is written here.
class _LegalDocumentConfirmation extends StatefulWidget {
  const _LegalDocumentConfirmation({
    required this.document,
    required this.language,
  });
  final LegalDocument document;
  final String language;

  @override
  State<_LegalDocumentConfirmation> createState() =>
      _LegalDocumentConfirmationState();
}

class _LegalDocumentConfirmationState
    extends State<_LegalDocumentConfirmation> {
  final _scroll = ScrollController();
  bool _reachedEnd = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkEnd);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkEnd());
  }

  void _checkEnd() {
    if (!mounted || _reachedEnd || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.hasContentDimensions &&
        position.pixels >= position.maxScrollExtent - 0.5) {
      setState(() => _reachedEnd = true);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = LegalStrings(widget.language);
    final document = widget.document;
    final terms = document.kind == LegalDocumentKind.terms;
    final label = t(terms ? LegalMessage.acceptTerms : LegalMessage.ackPrivacy);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: SizedBox(
        key: const ValueKey('legal-document-panel'),
        width: (MediaQuery.sizeOf(context).width * .78).clamp(560.0, 820.0),
        height: (MediaQuery.sizeOf(context).height * .88).clamp(720.0, 1000.0),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t(terms ? LegalMessage.terms : LegalMessage.privacy),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('legal-document-cancel'),
                    tooltip: t(LegalMessage.close),
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Divider(),
              Expanded(
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _checkEnd(),
                    );
                    return false;
                  },
                  child: Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      key: const ValueKey('legal-document-scroll'),
                      controller: _scroll,
                      padding: const EdgeInsets.only(right: 12, bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${t(LegalMessage.version)}: ${document.version}',
                          ),
                          Text(
                            '${t(LegalMessage.documentLanguage)}: ${document.language}',
                          ),
                          const Divider(),
                          SelectableText(document.text),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (MediaQuery.sizeOf(context).height * .24).clamp(
                    64.0,
                    180.0,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Semantics(
                      label: label,
                      child: Checkbox(
                        key: ValueKey(terms ? 'legal-terms' : 'legal-privacy'),
                        value: _checked,
                        onChanged: _reachedEnd
                            ? (value) =>
                                  setState(() => _checked = value == true)
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      // Keep the measured footer height when the hint goes
                      // away, so the document viewport never changes extent.
                      child: Stack(
                        children: [
                          Visibility(
                            visible: !_reachedEnd,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: SingleChildScrollView(
                              primary: false,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    t(LegalMessage.scrollToEnd),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(label),
                                ],
                              ),
                            ),
                          ),
                          if (_reachedEnd)
                            Positioned.fill(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: SingleChildScrollView(
                                  key: const ValueKey('legal-ready-viewport'),
                                  primary: false,
                                  child: Text(
                                    label,
                                    key: const ValueKey('legal-ready-label'),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton(
                  key: const ValueKey('legal-document-confirm'),
                  onPressed: _reachedEnd && _checked
                      ? () => Navigator.pop(context, true)
                      : null,
                  child: Text(
                    t(
                      terms
                          ? LegalMessage.confirmTerms
                          : LegalMessage.confirmPrivacy,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Read-only document viewer for pre-authentication information.
/// Viewing never creates an acceptance intent.
final class LegalDocumentReader {
  static Future<void> open(
    BuildContext context, {
    required LegalDocument document,
    required String language,
  }) {
    final t = LegalStrings(language);
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          t(
            document.kind == LegalDocumentKind.terms
                ? LegalMessage.terms
                : LegalMessage.privacy,
          ),
        ),
        content: SizedBox(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${t(LegalMessage.version)}: ${document.version}'),
              Text('${t(LegalMessage.documentLanguage)}: ${document.language}'),
              const Divider(),
              SelectableText(document.text),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t(LegalMessage.close)),
          ),
        ],
      ),
    );
  }
}
