import 'package:material_ui/material_ui.dart';

import '../../core/product_analytics.dart';

import '../../core/legal_acceptance.dart';
import '../../core/legal_release_bundle.dart';
import '../../core/login_strings.dart';
import '../../core/oobe_strings.dart';
import '../../core/oobe_preferences.dart';
import 'first_run_frame.dart';
import 'initial_language_screen.dart';
import 'legal_acceptance_dialog.dart';
import 'oobe_guide.dart';
import 'setup_visibility.dart';
import '../../shared/widgets/skolary_wordmark.dart';

/// Reuses the real first-run screens without invoking authentication,
/// account eligibility, acceptance persistence or preference writes.
class FirstRunReplay extends StatefulWidget {
  const FirstRunReplay({
    super.key,
    required this.language,
    required this.reduceMotion,
    required this.bundle,
  });
  final String language;
  final bool reduceMotion;
  final LegalDocumentBundle bundle;

  static Future<void> open(
    BuildContext context, {
    required String language,
    required bool reduceMotion,
  }) async {
    final bundle = await LegalReleaseBundle.load();
    if (!context.mounted) return;
    await SetupVisibilityScope.during(
      context,
      () => Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => FirstRunReplay(
            language: language,
            reduceMotion: reduceMotion,
            bundle: bundle,
          ),
        ),
      ),
    );
  }

  @override
  State<FirstRunReplay> createState() => _FirstRunReplayState();
}

class _FirstRunReplayState extends State<FirstRunReplay> {
  final _brandSession = SkolaryWordmarkSession();
  late String _language = widget.language;
  int _phase = 0;
  bool _advancing = false;
  OobeChoice? _choice;

  Future<void> _advance(BuildContext routeContext) async {
    if (_advancing) return;
    setState(() => _advancing = true);
    try {
      final result = await LegalAcceptanceDialog.open(
        routeContext,
        bundle: widget.bundle,
        language: _language,
        fullscreen: true,
        previewOnly: true,
        analyticsChoiceAvailable: ProductAnalyticsPolicy.canCollect(),
        analyticsInitial: false,
        palette: firstRunPalette(_choice?.preset),
        step: 4,
      );
      if (!mounted || !routeContext.mounted || result == null) return;
      await OobeGuide.openSetup(
        routeContext,
        language: _language,
        reduceMotion: widget.reduceMotion,
        legalGate: true,
        previewOnly: true,
        initialChoice: _choice,
      );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _advancing = false);
    }
  }

  @override
  Widget build(BuildContext context) => SkolaryWordmarkScope(
    session: _brandSession,
    reduceMotion: widget.reduceMotion,
    child: Builder(builder: _buildPhase),
  );

  Widget _buildPhase(BuildContext context) {
    final t = OobeStrings(_language);
    if (_phase == 0) {
      return InitialLanguageScreen(
        selected: _language,
        saving: false,
        failed: false,
        legalGate: true,
        onClose: () => Navigator.pop(context),
        onSelect: (value) => setState(() => _language = value),
        onContinue: () => setState(() => _phase = 1),
      );
    }
    if (_phase == 1) {
      return OobeGuide(
        language: _language,
        setupMode: true,
        legalGate: true,
        previewOnly: true,
        appearanceOnly: true,
        reduceMotion: widget.reduceMotion,
        initialChoice: _choice,
        onAppearanceComplete: (choice) => setState(() {
          _choice = choice;
          _phase = 2;
        }),
        onAppearanceBack: () => setState(() => _phase = 0),
      );
    }
    final login = LoginStrings(_language);
    return FirstRunFrame(
      language: _language,
      step: 3,
      total: 6,
      palette: firstRunPalette(_choice?.preset),
      information: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: Icon(Icons.cloud_outlined, size: 72)),
          const SizedBox(height: 24),
          Text(
            t(OobeMessage.dataBody),
            style: const TextStyle(fontSize: 16, color: Colors.white70),
          ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(OobeMessage.connect),
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('oobe-replay-connect'),
            icon: const Icon(Icons.cloud_outlined),
            onPressed: _advancing ? null : () => _advance(context),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 52),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            label: Text(
              login(LoginMessage.loginCloud),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _advancing ? null : () => _advance(context),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 52),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            child: Text(login(LoginMessage.login), textAlign: TextAlign.center),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _advancing ? null : () => Navigator.pop(context),
          child: Text(t(OobeMessage.skip)),
        ),
        OutlinedButton(
          onPressed: _advancing ? null : () => setState(() => _phase = 1),
          child: Text(t(OobeMessage.back)),
        ),
      ],
    );
  }
}
