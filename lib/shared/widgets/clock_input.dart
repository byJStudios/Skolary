import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../l10n/calendar_ui_strings.dart';

/// Text-based 24-hour clock input. It does not depend on Android's radial
/// picker, which can overlap when the system text scale is enlarged.
class JStudiosV074ClockInput {
  const JStudiosV074ClockInput._();

  static String format(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  static int? parse(String input) {
    final clean = input.trim();
    final prepared = clean.contains(':')
        ? clean
        : JStudiosV075ClockFormatter.display(clean);
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(prepared);
    if (match == null) {
      return null;
    }
    final hours = int.parse(match.group(1)!);
    final minutes = int.parse(match.group(2)!);
    if (hours == 24 && minutes == 0) {
      return 1440;
    }
    if (hours > 23 || minutes > 59) {
      return null;
    }
    return hours * 60 + minutes;
  }

  static Future<int?> show(
    BuildContext context,
    int initial, {
    String? label,
    String language = 'de',
  }) => showDialog<int>(
    context: context,
    builder: (ctx) => _ClockDialog(
      initial: initial,
      label: label ?? CalendarUiStrings(language)(CalendarUiMessage.clock),
      language: language,
    ),
  );
}

/// Accepts numbers from a numeric keypad and keeps the colon automatically.
/// The raw digits stay authoritative; pasted HH:mm input also works.
class JStudiosV075ClockFormatter extends TextInputFormatter {
  const JStudiosV075ClockFormatter();

  static String display(String input) {
    final digits = input.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      return '';
    }
    final raw = digits.length > 4 ? digits.substring(0, 4) : digits;
    // 930 is a complete 09:30; 075 is an incomplete 07:5.
    if (raw.length == 3 && int.parse(raw[0]) > 2) {
      return '0${raw[0]}:${raw.substring(1)}';
    }
    if (raw.length < 2) {
      return raw;
    }
    return '${raw.substring(0, 2)}:${raw.substring(2)}';
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var input = newValue.text;
    // Backspace on the inserted colon must remove a preceding digit,
    // otherwise the user can get stuck deleting 07: → 07 → 07: forever.
    final oldColon = oldValue.text.indexOf(':');
    if (oldColon > 0 &&
        oldValue.selection.isCollapsed &&
        oldValue.selection.baseOffset == oldColon + 1 &&
        input == oldValue.text.replaceFirst(':', '') &&
        newValue.selection.baseOffset == oldColon) {
      input = input.replaceRange(oldColon - 1, oldColon, '');
    }
    final cursor = newValue.selection.baseOffset.clamp(0, input.length).toInt();
    final digitsBefore = input
        .substring(0, cursor)
        .replaceAll(RegExp(r'\D'), '')
        .length;
    final output = display(input);
    final digits = input.replaceAll(RegExp(r'\D'), '');
    final completeThree = digits.length == 3 && int.parse(digits[0]) > 2;
    final adjusted = completeThree
        ? (digitsBefore == 0
              ? 0
              : (digitsBefore == 1
                    ? 2
                    : digitsBefore == 2
                    ? 4
                    : 5))
        : (digitsBefore == 0
              ? 0
              : digitsBefore < 2
              ? digitsBefore
              : digitsBefore + 1);
    return TextEditingValue(
      text: output,
      selection: TextSelection.collapsed(
        offset: adjusted.clamp(0, output.length).toInt(),
      ),
    );
  }
}

/// Owns its editing controller for the entire dialog route lifecycle.
/// Never disposes a TextEditingController during a Navigator pop animation.
class _ClockDialog extends StatefulWidget {
  const _ClockDialog({
    required this.initial,
    required this.label,
    required this.language,
  });
  final int initial;
  final String label;
  final String language;

  @override
  State<_ClockDialog> createState() => _ClockDialogState();
}

class _ClockDialogState extends State<_ClockDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: JStudiosV074ClockInput.format(widget.initial),
    );
    _controller.addListener(_updated);
  }

  void _updated() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_updated);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = CalendarUiStrings(widget.language);
    final parsed = JStudiosV074ClockInput.parse(_controller.text);
    return AlertDialog(
      title: Text(widget.label),
      content: SizedBox(
        width: 290,
        child: TextField(
          key: const ValueKey('jstudios-clock-hhmm'),
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [const JStudiosV075ClockFormatter()],
          decoration: InputDecoration(
            labelText: u(CalendarUiMessage.clockFormat),
            hintText: '07:50',
            helperText: u(CalendarUiMessage.clockHelp),
            errorText: _controller.text.isEmpty || parsed != null
                ? null
                : u(CalendarUiMessage.clockInvalid),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) {
            final value = JStudiosV074ClockInput.parse(_controller.text);
            if (value != null) {
              Navigator.pop(context, value);
            }
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(u(CalendarUiMessage.cancel)),
        ),
        FilledButton(
          onPressed: parsed == null
              ? null
              : () => Navigator.pop(context, parsed),
          child: Text(u(CalendarUiMessage.apply)),
        ),
      ],
    );
  }
}
