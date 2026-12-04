import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import '../../features/dashboard/dashboard.dart';

enum JStudiosFlexPosture { normal, tabletop, book }

/// Uses Android-reported fold features. Window width alone is never treated
/// as evidence that the phone is physically half opened.
class JStudiosV046Posture {
  const JStudiosV046Posture._();

  static JStudiosFlexPosture detect(List<ui.DisplayFeature> features) {
    for (final feature in features) {
      if (feature.type != ui.DisplayFeatureType.fold &&
          feature.type != ui.DisplayFeatureType.hinge) {
        continue;
      }
      if (feature.state != ui.DisplayFeatureState.postureHalfOpened) {
        continue;
      }
      final rect = feature.bounds;
      if (rect.width == 0 && rect.height == 0) continue;
      return rect.width >= rect.height
          ? JStudiosFlexPosture.tabletop
          : JStudiosFlexPosture.book;
    }
    return JStudiosFlexPosture.normal;
  }

  static bool hasFlatFold(List<ui.DisplayFeature> features) {
    return features.any(
      (feature) =>
          (feature.type == ui.DisplayFeatureType.fold ||
              feature.type == ui.DisplayFeatureType.hinge) &&
          feature.state == ui.DisplayFeatureState.postureFlat,
    );
  }
}

/// v0.4.6. On a regular screen, the v0.4.5 dashboard is returned unchanged.
/// In tabletop/book posture, controls occupy their own scrollable pane.
class JStudiosV046FlexDashboard extends StatelessWidget {
  const JStudiosV046FlexDashboard({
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
    final posture = JStudiosV046Posture.detect(
      MediaQuery.of(context).displayFeatures,
    );
    if (posture == JStudiosFlexPosture.normal) {
      return JStudiosDashboard(
        settings: settings,
        texts: texts,
        onNavigate: onNavigate,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // Do not force a two-pane experience into a small/freeform window.
        if (constraints.maxWidth < 350 || constraints.maxHeight < 280) {
          return JStudiosDashboard(
            settings: settings,
            texts: texts,
            onNavigate: onNavigate,
          );
        }

        final first = _pane(
          context,
          key: const ValueKey('v046-summary-pane'),
          child: _summary(context),
        );
        final second = _pane(
          context,
          key: const ValueKey('v046-actions-pane'),
          child: _actions(context),
        );
        final tabletop = posture == JStudiosFlexPosture.tabletop;

        return Padding(
          padding: const EdgeInsets.all(14),
          child: tabletop
              ? Column(
                  key: const ValueKey('v046-flex-tabletop'),
                  children: [
                    Expanded(child: first),
                    const SizedBox(height: 16),
                    Expanded(child: second),
                  ],
                )
              : Row(
                  key: const ValueKey('v046-flex-book'),
                  children: [
                    Expanded(child: first),
                    const SizedBox(width: 16),
                    Expanded(child: second),
                  ],
                ),
        );
      },
    );
  }

  Widget _pane(
    BuildContext context, {
    required Key key,
    required Widget child,
  }) {
    final colors = Theme.of(context).colorScheme;
    final isOled = settings.themeMode == AppThemeMode.oled;
    return Container(
      key: key,
      width: double.infinity,
      decoration: BoxDecoration(
        color: isOled ? Colors.black : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: isOled
              ? const Color(0xFF31313B)
              : colors.outlineVariant.withValues(alpha: 0.38),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: child,
      ),
    );
  }

  Widget _summary(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = settings.hideGradePreviews
        ? texts('hidden')
        : texts('noData');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.view_agenda_rounded, color: colors.primary, size: 22),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                'Flex Mode',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          texts('dashboard'),
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 18),
        _metric(context, Icons.school_rounded, texts('average'), label),
        const SizedBox(height: 14),
        _metric(
          context,
          Icons.event_busy_rounded,
          texts('absenceStats'),
          texts('noData'),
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
        Icon(icon, color: colors.primary, size: 23),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(value, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actions(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          texts('quickActions'),
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 15),
        FilledButton.icon(
          key: const ValueKey('v046-open-grades'),
          onPressed: () => onNavigate(1),
          icon: const Icon(Icons.school_rounded),
          label: Text(texts('openGrades')),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 54),
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.tonalIcon(
          key: const ValueKey('v046-open-attendance'),
          onPressed: () => onNavigate(2),
          icon: const Icon(Icons.event_busy_rounded),
          label: Text(texts('openAbsences')),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 54),
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          texts('syncStatus'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          texts('notConnected'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
  }
}

/// A read-only diagnostic; no permissions, device model allowlists, or sensors.
/// An empty list means the system did not report a fold to Flutter.
class JStudiosV046FoldStatus extends StatelessWidget {
  const JStudiosV046FoldStatus({super.key, required this.language});

  final String language;

  @override
  Widget build(BuildContext context) {
    final features = MediaQuery.of(context).displayFeatures;
    final posture = JStudiosV046Posture.detect(features);
    const messages = <String, List<String>>{
      'de': [
        'Halb geöffnet: Tischmodus',
        'Halb geöffnet: Buchmodus',
        'Display vollständig geöffnet',
        'Kein Faltstatus vom System gemeldet',
      ],
      'en': [
        'Half-opened: tabletop mode',
        'Half-opened: book mode',
        'Display fully open',
        'No fold posture reported by the system',
      ],
      'lb': [
        'Hallef op: Dëschmodus',
        'Hallef op: Buchmodus',
        'Bildschierm ganz op',
        'Kee Faltstatus vum System gemellt',
      ],
      'ru': [
        'Полуоткрыт: настольный режим',
        'Полуоткрыт: режим книги',
        'Экран полностью раскрыт',
        'Система не сообщает положение сгиба',
      ],
      'pl': [
        'Częściowo otwarty: tryb stołowy',
        'Częściowo otwarty: tryb książki',
        'Ekran całkowicie otwarty',
        'System nie zgłasza stanu złożenia',
      ],
      'tr': [
        'Yarı açık: masa modu',
        'Yarı açık: kitap modu',
        'Ekran tamamen açık',
        'Sistem katlama durumunu bildirmiyor',
      ],
      'uk': [
        'Напіввідкрито: настільний режим',
        'Напіввідкрито: книжковий режим',
        'Екран повністю відкрито',
        'Система не повідомляє стан згину',
      ],
    };
    final values = messages[language] ?? messages['en']!;
    final statusIndex = switch (posture) {
      JStudiosFlexPosture.tabletop => 0,
      JStudiosFlexPosture.book => 1,
      JStudiosFlexPosture.normal =>
        JStudiosV046Posture.hasFlatFold(features) ? 2 : 3,
    };
    final status = values[statusIndex];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.screen_rotation_rounded,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Flex Mode', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 5),
              Text(status, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
  }
}
