import 'package:material_ui/material_ui.dart';

import '../../core/app_strings.dart';
import '../../core/login_strings.dart';
import '../../core/oobe_strings.dart';
import 'first_run_frame.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/widgets/skolary_wordmark.dart';
import '../../shared/widgets/web_source_offer.dart';

/// Device language selection before any account authentication.
class InitialLanguageScreen extends StatelessWidget {
  const InitialLanguageScreen({
    super.key,
    required this.selected,
    required this.saving,
    required this.failed,
    required this.onSelect,
    required this.onContinue,
    this.legalGate = false,
    this.onClose,
  });
  final String selected;
  final bool saving, failed, legalGate;
  final ValueChanged<String> onSelect;
  final VoidCallback onContinue;
  final VoidCallback? onClose;
  @override
  Widget build(BuildContext context) {
    final t = LoginStrings(selected);
    final duration =
        MediaQuery.disableAnimationsOf(context) ||
            (SkolaryWordmarkScope.of(context)?.reduceMotion ?? false)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return FirstRunFrame(
      language: selected,
      step: 1,
      total: legalGate ? 6 : 5,
      information: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: Icon(Icons.language_rounded, size: 72)),
          const SizedBox(height: 24),
          Text(
            OobeStrings(selected)(OobeMessage.welcomeBody),
            style: const TextStyle(fontSize: 18, color: Colors.white70),
          ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            OobeStrings(selected)(OobeMessage.welcome),
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Text(
            t(LoginMessage.chooseInitialLanguage),
            style: const TextStyle(fontSize: 20, color: Colors.white70),
          ),
          const SizedBox(height: 20),
          for (final entry in AppStrings.languageNames.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  color: entry.key == selected
                      ? JStudiosV073GlassTheme.defaults.selected
                      : JStudiosV073GlassTheme.defaults.low,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: ListTile(
                    key: ValueKey('first-language-${entry.key}'),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    selected: entry.key == selected,
                    selectedColor: Colors.white,
                    title: Text(entry.value),
                    trailing: AnimatedSwitcher(
                      duration: duration,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: Icon(
                        key: ValueKey(entry.key == selected),
                        entry.key == selected
                            ? Icons.check_circle_outline
                            : Icons.radio_button_unchecked,
                      ),
                    ),
                    enabled: !saving,
                    onTap: () => onSelect(entry.key),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 16),
          if (failed) Text(t(LoginMessage.preferenceFailed)),
          if (saving) const LinearProgressIndicator(),
          if (WebSourceOffer.available) WebSourceOffer(language: selected),
        ],
      ),
      actions: [
        if (onClose != null)
          TextButton(
            onPressed: onClose,
            child: Text(OobeStrings(selected)(OobeMessage.skip)),
          ),
        FilledButton(
          key: const ValueKey('first-language-continue'),
          onPressed: saving ? null : onContinue,
          child: Text(t(LoginMessage.continueLanguage)),
        ),
      ],
    );
  }
}
