// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;

import '../../core/microsoft_user.dart';
import '../../core/user_profile.dart';

enum ProfileField { name, biography, country, photo }

/// A separate account-bound document. Old clients never write this file.
/// Null photo is an explicit tombstone, not an instruction to migrate a
/// legacy local photo again. No timestamps, email or tokens are serialized.
final class ProfileDocument {
  static const filename = 'skolary-profile-v1.json';
  static const maxPhotoBytes = 1024 * 1024;
  static const maxDocumentBytes = 1500 * 1024;
  static final _accountPattern = RegExp(r'^[a-f0-9]{64}$');

  static String accountFor(MicrosoftUser user) => sha256
      .convert(
        utf8.encode(
          jsonEncode([user.tenantId.toLowerCase(), user.id.toLowerCase()]),
        ),
      )
      .toString();

  ProfileDocument({
    required this.account,
    required this.profile,
    Uint8List? photo,
  }) : _photo = photo == null ? null : Uint8List.fromList(photo) {
    if (!_accountPattern.hasMatch(account) ||
        profile.displayName.trim().isEmpty ||
        profile.displayName.length > 160 ||
        profile.biography.length > 800 ||
        !europeanCountries.containsKey(profile.country)) {
      throw const FormatException('Invalid profile fields');
    }
    if (_photo != null) {
      if (_photo.isEmpty || _photo.length > maxPhotoBytes) {
        throw const FormatException('Invalid profile photo size');
      }
      final header = image.JpegDecoder().startDecode(_photo);
      if (header == null || header.width != 256 || header.height != 256) {
        throw const FormatException('Invalid normalized profile photo');
      }
      if (image.decodeJpg(_photo) == null) {
        throw const FormatException('Unreadable profile photo');
      }
    }
  }

  final String account;
  final LocalUserProfile profile;
  final Uint8List? _photo;
  Uint8List? get photo => _photo == null ? null : Uint8List.fromList(_photo);
  String? get photoEncoded => _photo == null ? null : base64Encode(_photo);

  String? value(ProfileField field) => switch (field) {
    ProfileField.name => profile.displayName,
    ProfileField.biography => profile.biography,
    ProfileField.country => profile.country,
    ProfileField.photo => photoEncoded,
  };

  ProfileDocument overlay({
    required ProfileDocument before,
    required ProfileDocument after,
    Set<ProfileField>? fields,
  }) {
    if (account != before.account || account != after.account) {
      throw const FormatException('Profile account mismatch');
    }
    String? selected(ProfileField field) =>
        (fields?.contains(field) ?? (before.value(field) != after.value(field)))
        ? after.value(field)
        : value(field);
    final encoded = selected(ProfileField.photo);
    return ProfileDocument(
      account: account,
      profile: LocalUserProfile(
        displayName: selected(ProfileField.name)!,
        biography: selected(ProfileField.biography)!,
        country: selected(ProfileField.country)!,
      ),
      photo: encoded == null ? null : base64Decode(encoded),
    );
  }

  String encode() => jsonEncode({
    'schema': 1,
    'account': account,
    'name': profile.displayName,
    'biography': profile.biography,
    'country': profile.country,
    'photo': photoEncoded,
  });

  static ProfileDocument decode(String raw, String expectedAccount) {
    if (raw.length > maxDocumentBytes ||
        utf8.encode(raw).length > maxDocumentBytes) {
      throw const FormatException('Profile document too large');
    }
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic> ||
        json.length != 6 ||
        json['schema'] != 1 ||
        json['account'] != expectedAccount ||
        json['name'] is! String ||
        json['biography'] is! String ||
        json['country'] is! String ||
        !json.containsKey('photo') ||
        (json['photo'] != null && json['photo'] is! String)) {
      throw const FormatException('Invalid profile document');
    }
    return ProfileDocument(
      account: expectedAccount,
      profile: LocalUserProfile(
        displayName: json['name'] as String,
        biography: json['biography'] as String,
        country: json['country'] as String,
      ),
      photo: json['photo'] == null
          ? null
          : base64Decode(json['photo'] as String),
    );
  }

  /// Three-way comparison of the last observed values, the explicit local
  /// edits and the latest cloud document. Same-field divergent edits are
  /// retained as conflicts, never silently overwritten.
  static ProfileMerge merge({
    required ProfileDocument base,
    required ProfileDocument local,
    required ProfileDocument remote,
  }) {
    if (base.account != local.account || base.account != remote.account) {
      throw const FormatException('Profile account mismatch');
    }
    final conflicts = <ProfileField>{};
    final values = <ProfileField, String?>{};
    for (final field in ProfileField.values) {
      final original = base.value(field);
      final edited = local.value(field);
      final current = remote.value(field);
      if (edited == original || edited == current) {
        values[field] = current;
      } else if (current == original) {
        values[field] = edited;
      } else {
        conflicts.add(field);
        values[field] = current;
      }
    }
    return ProfileMerge(
      document: ProfileDocument(
        account: base.account,
        profile: LocalUserProfile(
          displayName: values[ProfileField.name]!,
          biography: values[ProfileField.biography]!,
          country: values[ProfileField.country]!,
        ),
        photo: values[ProfileField.photo] == null
            ? null
            : base64Decode(values[ProfileField.photo]!),
      ),
      conflicts: Set.unmodifiable(conflicts),
    );
  }
}

final class ProfileMerge {
  const ProfileMerge({required this.document, required this.conflicts});
  final ProfileDocument document;
  final Set<ProfileField> conflicts;
}
