import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart';
import '../../core/updates/ota_panel_model.dart';
import '../../core/updates/ota_manifest.dart';
import '../../shared/design/glass_theme.dart';
import '../../shared/design/wavy_progress_indicator.dart';
import 'connected_row_radius.dart';
import 'ota_version_chip.dart';
import 'ota_text.dart';

class OtaSurface extends StatelessWidget {
  const OtaSurface({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.icon = const Icon(Icons.system_update_alt),
  });
  final Widget title, content, icon;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600;
    final short =
        size.height < 420 || MediaQuery.textScalerOf(context).scale(16) > 24;
    final accent = JStudiosV073GlassTheme.illustration(context);
    return AlertDialog(
      alignment: compact ? Alignment.bottomCenter : Alignment.center,
      insetPadding: compact ? EdgeInsets.zero : const EdgeInsets.all(16),
      constraints: BoxConstraints(
        minWidth: compact ? size.width : 0,
        maxWidth: compact ? size.width : 468,
        maxHeight: size.height * .94,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: const Radius.circular(28),
          bottom: Radius.circular(compact ? 0 : 28),
        ),
      ),
      scrollable: true,
      icon: short ? null : icon,
      iconColor: accent,
      title: title,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            content,
            if (short)
              Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
          ],
        ),
      ),
      actions: short ? null : actions,
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    );
  }
}

class OtaVersions extends StatelessWidget {
  const OtaVersions(this.language, {super.key, this.offer, this.channel});
  final String language;
  final OtaManifest? offer;
  final String? channel;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = JStudiosV073GlassTheme.illustration(context);
    final target = offer;
    Widget row(bool first, String version, String build, String lane) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: first
                ? theme.colorScheme.surfaceContainer
                : accent.withValues(alpha: .13),
            borderRadius: connectedRowRadius(
              first: first,
              last: !first || target == null,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (first ? OtaText.installed : OtaText.target).inLanguage(
                        language,
                      ),
                      style: theme.textTheme.titleSmall,
                    ),
                    Text('b$build · $lane', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: OtaVersionChip(
                  version: version,
                  colorScheme: theme.colorScheme,
                  isNew: !first,
                ),
              ),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(
          true,
          'v${JStudiosAppVersion.name}',
          JStudiosAppVersion.build,
          channel ?? target?.channel.name ?? JStudiosAppVersion.candidate,
        ),
        if (target != null) ...[
          const SizedBox(height: 3),
          row(
            false,
            target.displayVersion,
            target.build.toString(),
            target.channel.name,
          ),
        ],
      ],
    );
  }
}

// Preserve the selected primary wherever possible, including the stop dot.
// A custom OLED accent can be as dark as the dialog itself.
Color _progressInk(Color primary, Color background) {
  final base = background.computeLuminance();
  final pole = base < .18 ? Colors.white : Colors.black;
  for (int step = 0; step < 32; step++) {
    final ink = step == 0 ? primary : Color.lerp(primary, pole, step / 32)!;
    final track = Color.alphaBlend(ink.withValues(alpha: .20), background);
    final a = ink.computeLuminance() + .05;
    final b = track.computeLuminance() + .05;
    if (a >= 3.05 * b || b >= 3.05 * a) return ink;
  }
  return pole;
}

class OtaProgress extends StatelessWidget {
  const OtaProgress(this.model, this.language, {super.key, this.background});
  final Color? background;
  final OtaUpdatePanelModel model;
  final String language;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = _progressInk(
      theme.colorScheme.primary,
      background ??
          theme.dialogTheme.backgroundColor ??
          theme.colorScheme.surfaceContainerHigh,
    );
    final n = model.received, total = model.total;
    final known = total > 0 && n >= 0 && n <= total;
    final ratio = known ? n / total : null;
    String amount(int bytes) => bytes < 1024
        ? '$bytes B'
        : bytes < 1048576
        ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
        : '${(bytes / 1048576).toStringAsFixed(1)} MiB';
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WavyProgressIndicator(
            value: ratio,
            semanticsLabel: OtaText.downloading.inLanguage(language),
            color: ink,
            trackColor: ink.withValues(alpha: .20),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(known ? '${amount(n)} / ${amount(total)}' : amount(n)),
              if (known)
                Text(
                  '${n * 100 ~/ total} %',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
            ],
          ),
          if (known && n == total) Text(OtaText.verify.inLanguage(language)),
        ],
      ),
    );
  }
}
