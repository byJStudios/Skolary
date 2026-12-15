import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Public source references are supplied by the reviewed Web assembly.
/// No source link is shown by native builds or unconfigured local previews.
class WebSourceOffer extends StatelessWidget {
  const WebSourceOffer({super.key, required this.language});

  final String language;
  static const sourceCommit = String.fromEnvironment(
    'SKOLARY_WEB_SOURCE_COMMIT',
  );
  static bool get configured =>
      RegExp(r'^[a-f0-9]{40}$').hasMatch(sourceCommit);
  static bool get available => kIsWeb && configured;

  static Uri get treeUri =>
      Uri.https('github.com', '/byJStudios/Skolary/tree/$sourceCommit');
  static Uri get archiveUri =>
      Uri.https('github.com', '/byJStudios/Skolary/archive/$sourceCommit.zip');

  String get _label => switch (language) {
    'de' => 'Quellcode (GPLv3)',
    'lb' => 'Quellcode (GPLv3)',
    'ru' => 'Исходный код (GPLv3)',
    'pl' => 'Kod źródłowy (GPLv3)',
    'tr' => 'Kaynak kodu (GPLv3)',
    'uk' => 'Вихідний код (GPLv3)',
    _ => 'Source code (GPLv3)',
  };

  Future<void> _open(BuildContext context, Uri uri) async {
    try {
      if (await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      )) {
        return;
      }
    } catch (_) {}
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: SelectableText(uri.toString())));
  }

  @override
  Widget build(BuildContext context) => !configured
      ? const SizedBox.shrink()
      : Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              key: const ValueKey('skolary-web-source-tree'),
              onPressed: () => _open(context, treeUri),
              child: Text(_label),
            ),
            TextButton(
              key: const ValueKey('skolary-web-source-zip'),
              onPressed: () => _open(context, archiveUri),
              child: const Text('ZIP'),
            ),
          ],
        );
}
