import 'package:material_ui/material_ui.dart';

/// Measures one line with the same inherited typography as the rendered text.
class SubjectLabel extends StatelessWidget {
  const SubjectLabel(
    this.name,
    this.code, {
    super.key,
    this.style,
    this.suffix = '',
  });
  final String name, suffix;
  final String? code;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      var resolved = DefaultTextStyle.of(context).style.merge(style);
      if (MediaQuery.boldTextOf(context)) {
        resolved = resolved.merge(const TextStyle(fontWeight: FontWeight.bold));
      }
      final short = code?.trim() ?? '';
      var label = name + suffix;
      if (short.isNotEmpty && short != name && box.hasBoundedWidth) {
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          locale: Localizations.maybeLocaleOf(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        bool fits(String value) {
          painter.text = TextSpan(text: value, style: resolved);
          painter.layout();
          return !painter.didExceedMaxLines && painter.width <= box.maxWidth;
        }

        if (!fits(label) && fits(short + suffix)) label = short + suffix;
        painter.dispose();
      }
      return Text(
        label,
        style: style,
        semanticsLabel: name + suffix,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}
