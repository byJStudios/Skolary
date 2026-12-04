import 'package:material_ui/material_ui.dart';

/// Render the existing credit heart independently of platform emoji fonts.
class SkolaryCredits extends StatelessWidget {
  const SkolaryCredits({super.key, this.style});

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final fontSize =
        style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'Made with '),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Icon(
              Icons.favorite,
              color: Colors.redAccent,
              size: fontSize,
              semanticLabel: 'heart',
            ),
          ),
          const TextSpan(text: ' by Julian Schmitz from JStudios'),
        ],
      ),
      style: style,
      textAlign: TextAlign.center,
    );
  }
}
