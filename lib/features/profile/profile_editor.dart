import '../../domain/sync/profile_document.dart' show ProfileField;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/profile_photo.dart';
import '../../core/user_profile.dart';
import '../../shared/l10n/profile_ui_strings.dart';
import '../../shared/widgets/language_flag.dart';
import 'photo_crop.dart';

// Skolary by JStudios
// v0.3.6 - Profil-Editor mit SVG-Landesflaggen

class ProfileEditResult {
  const ProfileEditResult({
    required this.profile,
    required this.photo,
    required this.photoChanged,
  });

  final LocalUserProfile profile;
  final Uint8List? photo;
  final bool photoChanged;
}

class JStudiosProfileEditor extends StatefulWidget {
  const JStudiosProfileEditor({
    super.key,
    required this.profile,
    required this.initialPhoto,
    this.language = 'de',
    this.cloudProfile = false,
    this.syncPending = false,
    this.onSave,
    this.field,
  });

  final LocalUserProfile profile;
  final Uint8List? initialPhoto;
  final String language;
  final bool cloudProfile;
  final bool syncPending;
  final ProfileField? field;
  final Future<void> Function(ProfileEditResult)? onSave;

  @override
  State<JStudiosProfileEditor> createState() => _JStudiosProfileEditorState();
}

class _JStudiosProfileEditorState extends State<JStudiosProfileEditor> {
  ProfileUiStrings get _u => ProfileUiStrings(widget.language);
  late final TextEditingController _name;
  late final TextEditingController _bio;

  late String _country;

  Uint8List? _photo;
  bool _photoChanged = false;
  bool _loadingPhoto = false;
  bool _saving = false;

  String? _photoError;

  @override
  void initState() {
    super.initState();

    _name = TextEditingController(text: widget.profile.displayName);

    _bio = TextEditingController(text: widget.profile.biography);

    _country = europeanCountries.containsKey(widget.profile.country)
        ? widget.profile.country
        : 'DE';

    _photo = widget.initialPhoto;
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _choosePhoto() async {
    if (_loadingPhoto) return;

    setState(() {
      _loadingPhoto = true;
      _photoError = null;
    });

    try {
      // The original aspect ratio must be preserved BEFORE the user crops.
      final image = await ProfilePhotoRepository.chooseForInteractiveCrop();
      if (!mounted || image == null) return;

      // Keep the edit form open while the crop dialog is shown.
      final cropped = await JStudiosV075PhotoCrop.show(
        context,
        image,
        language: widget.language,
      );
      if (!mounted || cropped == null) return;
      setState(() {
        _photo = cropped;
        _photoChanged = true;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _photoError = error.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingPhoto = false;
        });
      }
    }
  }

  void _removePhoto() {
    setState(() {
      _photo = null;
      _photoChanged = true;
      _photoError = null;
    });
  }

  Future<void> _save() async {
    if (_loadingPhoto || _saving) return;

    final displayName = _name.text.trim();

    if (displayName.isEmpty) {
      setState(() {
        _photoError = _u(ProfileUiMessage.nameRequired);
      });
      return;
    }

    final result = ProfileEditResult(
      profile: LocalUserProfile(
        displayName: displayName,
        biography: _bio.text.trim(),
        country: _country,
      ),
      photo: _photo,
      photoChanged: _photoChanged,
    );
    final save = widget.onSave;
    if (save != null) {
      setState(() {
        _saving = true;
        _photoError = null;
      });
      try {
        await save(result);
      } catch (_) {
        if (mounted) {
          setState(() {
            _saving = false;
            _photoError = _u(ProfileUiMessage.saveFailed);
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() => _saving = false);
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(
          _u(switch (widget.field) {
            ProfileField.name => ProfileUiMessage.displayName,
            ProfileField.photo =>
              _photo == null
                  ? ProfileUiMessage.choosePhoto
                  : ProfileUiMessage.changePhoto,
            ProfileField.country => ProfileUiMessage.flag,
            ProfileField.biography => ProfileUiMessage.biography,
            null => ProfileUiMessage.edit,
          }),
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.field == null ||
                    widget.field == ProfileField.photo) ...[
                  Center(
                    child: CircleAvatar(
                      radius: 55,
                      backgroundColor: colorScheme.primaryContainer,
                      foregroundImage: _photo == null
                          ? null
                          : MemoryImage(_photo!),
                      child: _photo == null
                          ? Icon(
                              Icons.person_outline,
                              size: 55,
                              color: colorScheme.onPrimaryContainer,
                            )
                          : null,
                    ),
                  ),

                  const SizedBox(height: 15),

                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _loadingPhoto || _saving
                            ? null
                            : _choosePhoto,
                        icon: _loadingPhoto
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.add_photo_alternate_outlined),
                        label: Text(
                          _photo == null
                              ? _u(ProfileUiMessage.choosePhoto)
                              : _u(ProfileUiMessage.changePhoto),
                        ),
                      ),

                      if (_photo != null)
                        TextButton.icon(
                          onPressed: _loadingPhoto || _saving
                              ? null
                              : _removePhoto,
                          icon: const Icon(Icons.delete_outline),
                          label: Text(_u(ProfileUiMessage.remove)),
                        ),
                    ],
                  ),

                  const SizedBox(height: 8),

                  Text(
                    _u(
                      widget.cloudProfile
                          ? (widget.syncPending
                                ? ProfileUiMessage.syncPending
                                : ProfileUiMessage.photoSync)
                          : ProfileUiMessage.photoLocal,
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (_photoError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _photoError!,
                    style: TextStyle(color: colorScheme.error),
                    textAlign: TextAlign.center,
                  ),
                ],

                if (widget.field == null) const SizedBox(height: 24),
                if (widget.field == null || widget.field == ProfileField.name)
                  TextField(
                    controller: _name,
                    enabled: !_saving,
                    maxLength: 40,
                    decoration: InputDecoration(
                      labelText: _u(ProfileUiMessage.displayName),
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.badge_outlined),
                    ),
                  ),

                if (widget.field == null) const SizedBox(height: 8),
                if (widget.field == null ||
                    widget.field == ProfileField.biography)
                  TextField(
                    controller: _bio,
                    enabled: !_saving,
                    maxLength: 200,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: _u(ProfileUiMessage.biography),
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.description_outlined),
                    ),
                  ),

                if (widget.field == null) const SizedBox(height: 8),
                if (widget.field == null ||
                    widget.field == ProfileField.country)
                  DropdownButtonFormField<String>(
                    initialValue: _country,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: _u(ProfileUiMessage.flag),
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      for (final item in europeanCountries.entries)
                        DropdownMenuItem<String>(
                          value: item.key,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              JStudiosFlag(code: item.key, size: 30),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  jstudiosCountryName(
                                    item.key,
                                    language: widget.language,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() {
                                _country = value;
                              });
                            }
                          },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(_u(ProfileUiMessage.cancel)),
          ),
          FilledButton.icon(
            onPressed: _loadingPhoto || _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(_u(ProfileUiMessage.save)),
          ),
        ],
      ),
    );
  }
}
