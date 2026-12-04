import 'package:material_ui/material_ui.dart';

import '../../core/backup_strings.dart';

class BackupPasswordDialog extends StatefulWidget {
  const BackupPasswordDialog({
    super.key,
    required this.title,
    required this.repeat,
    required this.language,
  });
  final String title;
  final bool repeat;
  final String language;

  @override
  State<BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<BackupPasswordDialog> {
  final _first = TextEditingController();
  final _second = TextEditingController();
  BackupStrings get _t => BackupStrings(widget.language);
  bool get _valid =>
      _first.text.runes.length >= 12 &&
      (!widget.repeat || _first.text == _second.text);

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController controller, String label) => TextField(
    controller: controller,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    maxLength: 256,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_t(BackupMessage.passwordHint)),
          _field(_first, _t(BackupMessage.password)),
          if (widget.repeat) _field(_second, _t(BackupMessage.repeatPassword)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_t(BackupMessage.cancel)),
      ),
      FilledButton(
        onPressed: _valid ? () => Navigator.pop(context, _first.text) : null,
        child: Text(_t(BackupMessage.proceed)),
      ),
    ],
  );
}
