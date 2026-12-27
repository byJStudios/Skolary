import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_version.dart';
import '../../core/updates/ota_manifest.dart';
import 'ota_surface.dart';
import 'ota_text.dart';
import 'ota_lock.dart' if (dart.library.js_interop) 'ota_lock_web.dart';

/// Display data only. Never used for admission, version decisions or installation.
class OtaHistory {
  OtaHistory(this.channel);
  final String channel;
  String get _prefix => 'skolary.ota.presentation.$channel';
  final _prefs = SharedPreferencesAsync();
  String? _cached;
  Future<void> remember(OtaManifest offer) async {
    if (offer.channel.name != channel || _cached == offer.fingerprint) return;
    _cached = offer.fingerprint;
    try {
      await _prefs.setString(
        '$_prefix.notes.${offer.version}+${offer.build}',
        jsonEncode(offer.notes),
      );
    } catch (_) {
      _cached = null;
    }
  }

  Future<String?> installedNotes(String language) async {
    try {
      final raw = await _prefs.getString(
        '$_prefix.notes.${JStudiosAppVersion.name}+${JStudiosAppVersion.build}',
      );
      if (raw == null) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      return (data[language] ?? data['en']) as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> present({
    required bool Function() safe,
    required void Function(String?) show,
    required String language,
    int? build,
    String version = JStudiosAppVersion.name,
  }) async {
    final current = build ?? int.parse(JStudiosAppVersion.build);
    try {
      await withOtaLock(() async {
        final previous = await _prefs.getInt('$_prefix.build');
        if (previous != null && current <= previous) return;
        if (previous == null) {
          await _prefs.setInt('$_prefix.build', current);
          return;
        }
        final key = '$_prefix.notes.$version+$current';
        String? notes;
        try {
          final raw = await _prefs.getString(key);
          if (raw != null) {
            final map = jsonDecode(raw) as Map<String, dynamic>;
            notes = (map[language] ?? map['en']) as String?;
          }
        } catch (_) {}
        if (!safe()) return;
        // Push synchronously before recording the display, including barrier/Back dismissals.
        show(notes);
        await _prefs.setInt('$_prefix.build', current);
        // Keep the installed version available in Settings. The build stamp
        // above is the sole one-time presentation gate.
        await _prefs.remove('$_prefix.notes.$version+$previous');
      });
    } catch (_) {
      // Unavailable local storage must never block update checks or workspace startup.
    }
  }
}

class OtaWelcome extends StatelessWidget {
  const OtaWelcome(this.language, this.channel, this.notes, {super.key});
  final String language, channel;
  final String? notes;
  @override
  Widget build(BuildContext context) => OtaSurface(
    icon: const Icon(Icons.check_circle_outline),
    title: Text(
      (notes == null ? OtaText.installed : OtaText.news).inLanguage(language),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OtaVersions(language, channel: channel),
        if (notes != null) ...[const SizedBox(height: 16), Text(notes!)],
      ],
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(OtaText.close.inLanguage(language)),
      ),
    ],
  );
}
