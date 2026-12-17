// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/language_flag.dart';
import '../../domain/sync/profile_document.dart';
import '../../shared/l10n/profile_ui_strings.dart';

/// Compare only divergent fields; no implicit selection and no raw payloads.
/// An empty returned set means all conflicting fields use the cloud value.
class ProfileConflictDialog extends StatefulWidget {
  const ProfileConflictDialog({
    super.key,
    required this.local,
    required this.remote,
    required this.fields,
    required this.language,
  });

  final ProfileDocument local;
  final ProfileDocument remote;
  final Set<ProfileField> fields;
  final String language;

  @override
  State<ProfileConflictDialog> createState() => _ProfileConflictDialogState();
}

class _ProfileConflictDialogState extends State<ProfileConflictDialog> {
  final _choices = <ProfileField, bool>{};
  ProfileUiStrings get _u => ProfileUiStrings(widget.language);

  String _label(ProfileField field) => _u(switch (field) {
    ProfileField.name => ProfileUiMessage.displayName,
    ProfileField.biography => ProfileUiMessage.biography,
    ProfileField.country => ProfileUiMessage.flag,
    ProfileField.photo => ProfileUiMessage.changePhoto,
  });

  Widget _value(ProfileDocument doc, ProfileField field) {
    if (field == ProfileField.photo) {
      final photo = doc.photo;
      return photo == null
          ? const Icon(Icons.person_outline, size: 44)
          : Image.memory(photo, width: 64, height: 64, fit: BoxFit.cover);
    }
    final value = field == ProfileField.country
        ? jstudiosCountryName(doc.profile.country, language: widget.language)
        : doc.value(field)!;
    return Text(value.isEmpty ? '—' : value);
  }

  Widget _choice(ProfileField field, bool local) {
    final doc = local ? widget.local : widget.remote;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChoiceChip(
          key: ValueKey('profile-conflict-${field.name}-$local'),
          label: Text(
            _u(
              local
                  ? ProfileUiMessage.syncKeepLocal
                  : ProfileUiMessage.syncKeepCloud,
            ),
          ),
          selected: _choices[field] == local,
          onSelected: (_) => setState(() => _choices[field] = local),
        ),
        _value(doc, field),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_u(ProfileUiMessage.syncConflict)),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final field in ProfileField.values.where(
              widget.fields.contains,
            )) ...[
              Text(
                _label(field),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _choice(field, true)),
                  const SizedBox(width: 12),
                  Expanded(child: _choice(field, false)),
                ],
              ),
              const SizedBox(height: 16),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_u(ProfileUiMessage.cancel)),
      ),
      FilledButton(
        key: const ValueKey('profile-conflict-save'),
        onPressed: _choices.length == widget.fields.length
            ? () => Navigator.pop(
                context,
                _choices.entries
                    .where((e) => e.value)
                    .map((e) => e.key)
                    .toSet(),
              )
            : null,
        child: Text(_u(ProfileUiMessage.save)),
      ),
    ],
  );
}
