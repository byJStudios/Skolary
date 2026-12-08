import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_selector/file_selector.dart';

import 'save_document.dart';

import '../features/settings/backup_password_dialog.dart';

import 'package:flutter/services.dart';

import 'access_control.dart';
import 'central_pilot_registry_backup.dart';
import 'microsoft_auth.dart';
import 'pilot_directory_lookup.dart';

// Skolary by JStudios
// Admin Panel - Version 0.3.1
//
// Der MaterialApp-Kontext liegt bewusst AUSSERHALB
// des StatefulWidgets mit den Admin-Aktionen.
//
// Dadurch funktionieren:
// - ScaffoldMessenger und SnackBars
// - MaterialLocalizations
// - Dialoge
// - Navigator
// - Zwischenablage-Benachrichtigungen

/// Enforces dark, readable foreground tokens on OLED-coloured admin cards.
/// The access control and signing logic are intentionally not touched.
class JStudiosV075AdminTheme {
  const JStudiosV075AdminTheme._();

  static ThemeData create(
    ThemeData parent, {
    Color? oledGlass,
    Color? oledAccent,
    bool oled = false,
  }) {
    final colors = parent.colorScheme;
    final isDark = oled || parent.brightness == Brightness.dark;
    final background = oled ? Colors.black : parent.scaffoldBackgroundColor;
    final accent = oledAccent ?? colors.primary;
    final glass = oledGlass ?? colors.surfaceContainerHigh;
    final outline = oled ? Color.lerp(glass, accent, 0.43)! : colors.outline;
    final scheme = colors.copyWith(
      brightness: isDark ? Brightness.dark : Brightness.light,
      primary: accent,
      onPrimary: ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
          ? Colors.white
          : Colors.black,
      primaryContainer: Color.lerp(background, accent, 0.28),
      onPrimaryContainer: isDark ? Colors.white : Colors.black,
      surface: background,
      onSurface: isDark ? const Color(0xFFF2F5FB) : const Color(0xFF18212D),
      onSurfaceVariant: isDark
          ? const Color(0xFFC5CEDC)
          : const Color(0xFF455466),
      surfaceContainerLow: Color.lerp(background, glass, 0.65),
      surfaceContainer: glass,
      surfaceContainerHigh: glass,
      surfaceContainerHighest: Color.lerp(glass, accent, 0.12),
      outline: outline,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: isDark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      canvasColor: glass,
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: glass,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26),
          side: BorderSide(color: outline),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: glass,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: outline),
        ),
      ),
    );
  }
}

class JStudiosAdminPanel extends StatelessWidget {
  const JStudiosAdminPanel({
    super.key,
    required this.admin,
    required this.access,
    required this.onClose,
    this.directoryLookup,
    this.oledGlass,
    this.oledAccent,
    this.oled = false,
  });

  final Color? oledGlass;
  final Color? oledAccent;
  final bool oled;
  final MicrosoftUser admin;
  final AccessControl access;
  final VoidCallback onClose;
  final Future<PilotDirectoryAccount> Function(String)? directoryLookup;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !AccessControl.isAdmin(admin)) {
      return const Scaffold(body: Center(child: Text('Zugriff verweigert.')));
    }
    return MaterialApp(
      title: 'JStudios Admin Panel',
      debugShowCheckedModeBanner: false,
      theme: JStudiosV075AdminTheme.create(
        Theme.of(context),
        oledGlass: oledGlass,
        oledAccent: oledAccent,
        oled: oled,
      ),
      home: _AdminPanelScreen(
        admin: admin,
        access: access,
        onClose: onClose,
        directoryLookup: directoryLookup,
      ),
    );
  }
}

class _AdminPanelScreen extends StatefulWidget {
  const _AdminPanelScreen({
    required this.admin,
    required this.access,
    required this.onClose,
    this.directoryLookup,
  });

  final MicrosoftUser admin;
  final AccessControl access;
  final VoidCallback onClose;
  final Future<PilotDirectoryAccount> Function(String)? directoryLookup;

  @override
  State<_AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<_AdminPanelScreen> {
  final TextEditingController _emailController = TextEditingController();

  List<IssuedAccess> _issued = [];
  int _consumed = 0;
  int? _approvalRevision;
  List<IssuedAccess> _legacy = [];
  String? _legacyError;

  String? _publicKey;
  String? _error;

  bool _busy = false;
  bool _refreshing = false;
  bool _registryConfirmed = false;
  int _refreshGeneration = 0;
  int _validDays = 30;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  bool get _ready =>
      _publicKey != null &&
      AccessControl.trustedPublicKey.isNotEmpty &&
      _publicKey == AccessControl.trustedPublicKey;

  Future<void> _refresh() async {
    final generation = ++_refreshGeneration;
    if (!mounted) return;
    setState(() {
      _refreshing = true;
      _registryConfirmed = false;
      _approvalRevision = null;
      _issued = [];
      _legacy = [];
      _legacyError = null;
      _error = null;
    });
    try {
      final key = await widget.access.localPublicKey(widget.admin);
      if (!mounted || generation != _refreshGeneration) return;
      setState(() => _publicKey = key);
      if (AccessControl.centralAuthorityEnabled && !_ready) return;
      final state = await widget.access.issuedRegistryState(widget.admin);
      List<IssuedAccess> legacy = [];
      String? legacyError;
      if (AccessControl.centralAuthorityEnabled) {
        try {
          legacy = await widget.access.legacyIssuedLicenses(widget.admin);
        } catch (_) {
          legacyError =
              'Die lokale Alt-Einladungsliste konnte nicht geprüft werden.';
        }
      }
      if (!mounted || generation != _refreshGeneration) return;
      setState(() {
        _issued = state.records;
        _consumed = state.consumed;
        _approvalRevision = state.revision;
        _legacy = legacy;
        _legacyError = legacyError;
        _registryConfirmed = true;
      });
    } catch (error) {
      if (!mounted || generation != _refreshGeneration) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted && generation == _refreshGeneration) {
        setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  // Der BuildContext dieses StatefulWidgets befindet
  // sich UNTERHALB von MaterialApp.
  //
  // Daher existieren ScaffoldMessenger, Navigator
  // und MaterialLocalizations als Vorfahren.
  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));

      if (mounted) {
        _message('In die Zwischenablage kopiert.');
      }
    } catch (error) {
      if (mounted) {
        _message('Kopieren fehlgeschlagen: $error');
      }
    }
  }

  Future<void> _createKey() async {
    await _perform(() async {
      await widget.access.createAdminKey(widget.admin);

      await _refresh();

      if (mounted) {
        _message('Admin-Schlüssel erfolgreich eingerichtet.');
      }
    });
  }

  Future<void> _issue() async {
    await _perform(() async {
      late final IssuedAccess record;
      var attemptedWrite = false;
      try {
        if (AccessControl.directoryAdmissionEnabled) {
          final lookup = widget.directoryLookup;
          final revision = _approvalRevision;
          if (lookup == null || revision == null || !_registryConfirmed) {
            throw StateError('Kontozuordnung nicht verfügbar.');
          }
          final email = PilotDirectoryLookup.normalizeUpn(
            _emailController.text,
          );
          final resolved = await lookup(email);
          if (!mounted ||
              !_ready ||
              !_registryConfirmed ||
              revision != _approvalRevision) {
            return;
          }
          if (resolved.userPrincipalName != email) {
            throw const PilotDirectoryException(
              PilotDirectoryFailure.unexpectedIdentity,
            );
          }
          attemptedWrite = true;
          record = await widget.access.approveResolvedAccount(
            widget.admin,
            resolved,
            revision,
          );
        } else {
          attemptedWrite = true;
          record = AccessControl.accountAdmissionEnabled
              ? await widget.access.approveAccount(
                  widget.admin,
                  _emailController.text,
                  _approvalRevision!,
                )
              : await widget.access.issueLicense(
                  admin: widget.admin,
                  email: _emailController.text,
                  validDays: _validDays,
                );
        }
      } catch (_) {
        if (attemptedWrite &&
            mounted &&
            AccessControl.centralAuthorityEnabled) {
          setState(() {
            _registryConfirmed = false;
            _issued = [];
          });
        }
        rethrow;
      }

      await _refresh();

      if (!mounted) return;

      if (AccessControl.accountAdmissionEnabled) {
        _message('Benutzer freigegeben. Keine Code-Eingabe erforderlich.');
      } else {
        await _showLicense(record);
      }

      if (mounted) {
        _emailController.clear();
      }
    });
  }

  List<IssuedAccess> get _pendingLegacy => [
    for (final record in _legacy)
      if (record.expiresAt.isAfter(DateTime.now()) &&
          !_issued.any(
            (r) =>
                r.email == record.email &&
                (AccessControl.accountAdmissionEnabled
                    ? r.approved
                    : !r.expiresAt.isBefore(record.expiresAt)),
          ))
        record,
  ];

  bool get _centralReadyForNewIssue =>
      !AccessControl.centralAuthorityEnabled ||
      (AccessControl.accountAdmissionEnabled
          ? (_approvalRevision != null &&
                (!AccessControl.directoryAdmissionEnabled ||
                    widget.directoryLookup != null))
          : (_consumed > 0 && _pendingLegacy.isEmpty && _legacyError == null));

  Future<void> _migrate(IssuedAccess record) async {
    if (_busy || !_ready || !_registryConfirmed) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Einladung zentral übernehmen?'),
        content: Text(
          'Die bisherige Einladung für ${record.email} wird serverseitig geprüft und mit unverändertem Ablaufdatum zentral freigegeben. Der alte Eintrag bleibt lokal erhalten. '
          '${AccessControl.directoryAdmissionEnabled
              ? 'Ordne danach das Microsoft-Konto über die Freigabeliste zu.'
              : AccessControl.accountAdmissionEnabled
              ? 'Die Person kann sich direkt mit ihrem Microsoft-Konto anmelden.'
              : 'Gib der Person anschließend den neuen Code, bevor sie auf den neuen Build wechselt.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Übernehmen'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    await _perform(() async {
      late final IssuedAccess migrated;
      try {
        migrated = await widget.access.migrateLegacyLicense(
          widget.admin,
          record,
        );
      } catch (_) {
        if (mounted) {
          setState(() {
            _registryConfirmed = false;
            _issued = [];
          });
        }
        rethrow;
      }
      await _refresh();
      if (mounted) {
        if (AccessControl.accountAdmissionEnabled) {
          _message('Benutzer zentral freigegeben.');
        } else {
          await _showLicense(migrated);
        }
      }
    });
  }

  String _date(DateTime value) {
    final day = value.day.toString().padLeft(2, '0');
    final month = value.month.toString().padLeft(2, '0');

    return '$day.$month.${value.year}';
  }

  Future<void> _showLicense(IssuedAccess record) async {
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Persönliche Einladung'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Benutzer: ${record.email}'),
                  const SizedBox(height: 8),
                  Text('Gültig bis: ${_date(record.expiresAt)}'),
                  const SizedBox(height: 18),
                  const Text(
                    'Dieser Code ist ausschließlich '
                    'für das vorgesehene '
                    'Microsoft-365-Konto gültig.',
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText(
                      record.license,
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: const Text('Schließen'),
            ),
            FilledButton.icon(
              onPressed: () {
                _copy(record.license);
              },
              icon: const Icon(Icons.copy_outlined),
              label: const Text('Code kopieren'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _backupKey() async {
    if (!mounted) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Privaten Schlüssel sichern'),
          content: const Text(
            'Der private Ed25519-Schlüssel kann '
            'gültige Benutzerfreigaben erzeugen.\n\n'
            'Speichere ihn ausschließlich in einem '
            'sicheren Passwortmanager oder '
            'an einem geschützten Offline-Ort.\n\n'
            'Niemals in eine APK, ein öffentliches '
            'Repository oder einen Chat einfügen.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Sicherung anzeigen'),
            ),
          ],
        );
      },
    );

    if (confirm != true || !mounted) return;

    await _perform(() async {
      final secret = await widget.access.exportPrivateKey(widget.admin);

      if (!mounted) return;

      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('Privater Schlüssel – Notfall-Backup'),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: SelectableText(
                  secret,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                },
                child: const Text('Schließen'),
              ),
              FilledButton.icon(
                onPressed: () {
                  _copy(secret);
                },
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Privaten Schlüssel kopieren'),
              ),
            ],
          );
        },
      );
    });
  }

  Future<void> _restoreKey() async {
    if (!mounted) return;

    final controller = TextEditingController();

    final backup = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Admin-Schlüssel wiederherstellen'),
          content: SizedBox(
            width: 500,
            child: TextField(
              controller: controller,
              maxLines: 3,
              obscureText: false,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Gesicherter privater Schlüssel',
                helperText: 'Nur den eigenen Notfall-Schlüssel einfügen.',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('Importieren'),
            ),
          ],
        );
      },
    );

    controller.dispose();

    if (backup == null || backup.isEmpty || !mounted) {
      return;
    }

    await _perform(() async {
      await widget.access.restoreAdminKey(widget.admin, backup);

      await _refresh();

      if (mounted) {
        _message('Admin-Schlüssel wiederhergestellt.');
      }
    });
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _metric(String title, String value) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(value, style: Theme.of(context).textTheme.headlineMedium),
          ],
        ),
      ),
    );
  }

  Widget _keySection() {
    return _section('Signaturschlüssel', [
      if (_publicKey == null)
        Text(
          AccessControl.trustedPublicKey.isEmpty
              ? 'Noch kein privater Admin-Schüssel eingerichtet.'
              : 'Der private Signaturschlüssel fehlt auf diesem Gerät. Importiere die passende Sicherung, um Benutzer freizugeben.',
        )
      else if (_ready)
        const Row(
          children: [
            Icon(Icons.verified_outlined, color: Colors.greenAccent),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Signaturschlüssel stimmt '
                'mit dem Build überein.',
              ),
            ),
          ],
        )
      else
        const Text(
          'Ein Schlüssel ist vorhanden. '
          'Der passende öffentliche '
          'Prüfschlüssel muss noch '
          'beim Build hinterlegt werden.',
        ),

      const SizedBox(height: 16),

      if (_publicKey != null) ...[
        const Text(
          'Öffentlicher Schlüssel',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        SelectableText(_publicKey!),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () {
              _copy(_publicKey!);
            },
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Öffentlichen Schlüssel kopieren'),
          ),
        ),
        const SizedBox(height: 14),
      ],

      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (_publicKey == null && AccessControl.trustedPublicKey.isEmpty)
            FilledButton.icon(
              onPressed: _busy ? null : _createKey,
              icon: const Icon(Icons.key_outlined),
              label: const Text('Admin-Schlüssel erstellen'),
            ),

          OutlinedButton.icon(
            onPressed: _busy ? null : _restoreKey,
            icon: const Icon(Icons.restore_outlined),
            label: const Text('Schlüssel wiederherstellen'),
          ),

          if (_publicKey != null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _backupKey,
              icon: const Icon(Icons.security_outlined),
              label: const Text('Notfall-Backup erstellen'),
            ),
        ],
      ),
    ]);
  }

  Widget _invitationSection() {
    return _section('Benutzer freigeben', [
      TextField(
        controller: _emailController,
        enabled: !_busy,
        keyboardType: TextInputType.emailAddress,
        autocorrect: false,
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          labelText: 'Schulische Microsoft-365-E-Mail',
          prefixIcon: Icon(Icons.alternate_email_outlined),
        ),
      ),
      const SizedBox(height: 14),
      if (!AccessControl.accountAdmissionEnabled)
        DropdownButtonFormField<int>(
          initialValue: _validDays,
          dropdownColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Gültigkeitsdauer',
          ),
          items: const [
            DropdownMenuItem(value: 30, child: Text('30 Tage')),
            DropdownMenuItem(value: 90, child: Text('90 Tage')),
            DropdownMenuItem(value: 180, child: Text('180 Tage')),
            DropdownMenuItem(value: 365, child: Text('365 Tage')),
          ],
          onChanged: _busy
              ? null
              : (value) {
                  if (value != null) {
                    setState(() {
                      _validDays = value;
                    });
                  }
                },
        ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed:
              _busy ||
                  !_ready ||
                  !_registryConfirmed ||
                  !_centralReadyForNewIssue
              ? null
              : _issue,
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: Text(
            AccessControl.accountAdmissionEnabled
                ? 'Benutzer freigeben'
                : 'Einladung ausstellen',
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text(
        AccessControl.accountAdmissionEnabled
            ? (AccessControl.directoryAdmissionEnabled
                  ? 'Gib den exakten Microsoft-Anmeldenamen ein. Skolary ordnet das Konto automatisch zu.'
                  : 'Gib die schulische Microsoft-E-Mail ein. Die Freigabe gilt bis zum Widerruf.')
            : AccessControl.centralAuthorityEnabled
            ? 'Freigaben werden ausschließlich durch die zentrale Instanz bestätigt. '
                  'Ohne Verbindung können keine neuen Einladungen ausgestellt werden.'
            : 'Jede Einladung wird digital signiert '
                  'und nach dem Microsoft-Login geprüft. '
                  'Der Build muss den passenden '
                  'öffentlichen Schlüssel enthalten.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ]);
  }

  Future<void> _exportRegistry() async {
    if (_busy || !_ready || !_registryConfirmed) return;
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const BackupPasswordDialog(
        title: 'Registry-Sicherung verschlüsseln',
        repeat: true,
        language: 'de',
      ),
    );
    if (!mounted || password == null) return;
    await _perform(() async {
      try {
        final backup = await widget.access.createRegistryBackup(
          widget.admin,
          password,
        );
        if (!mounted) return;
        final name =
            'Skolary_Registry_${backup.createdAt.toIso8601String().replaceAll(':', '-').replaceAll('.', '-')}.skolaryregistry';
        final saved = await saveDocument(
          bytes: backup.bytes,
          name: name,
          mimeType: 'application/octet-stream',
          extension: 'skolaryregistry',
          label: 'Skolary Registry',
          stillAllowed: () => mounted && AccessControl.isAdmin(widget.admin),
        );
        if (!saved) return;
        if (mounted) {
          _message(
            'Speichern angefordert. Prüfe die gespeicherte Datei separat.',
          );
        }
      } catch (_) {
        throw StateError(
          'Die verschlüsselte Registry-Sicherung konnte nicht erstellt oder gespeichert werden.',
        );
      }
    });
  }

  Future<void> _verifyRegistry() async {
    if (_busy) return;
    try {
      final file = await openFile();
      if (!mounted || file == null) return;
      final size = await file.length();
      if (size < 1 || size > CentralPilotRegistryBackupCodec.maxFileBytes) {
        throw const FormatException('Dateigröße ungültig.');
      }
      if (!mounted) return;
      final password = await showDialog<String>(
        context: context,
        builder: (_) => const BackupPasswordDialog(
          title: 'Registry-Sicherung prüfen',
          repeat: false,
          language: 'de',
        ),
      );
      if (!mounted || password == null) return;
      await _perform(() async {
        try {
          final data = BytesBuilder(copy: false);
          await for (final chunk in file.openRead()) {
            if (data.length + chunk.length >
                CentralPilotRegistryBackupCodec.maxFileBytes) {
              throw const FormatException();
            }
            data.add(chunk);
          }
          if (!mounted) return;
          final result = await widget.access.verifyRegistryBackup(
            widget.admin,
            data.takeBytes(),
            password,
          );
          if (mounted) {
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Sicherung kryptografisch bestätigt'),
                content: Text(
                  'Freigaben: ${result.count} / 100\nStand: ${result.createdAt.toLocal()}\nHistorische Momentaufnahme. Kein Import und keine Aussage, dass sie heute noch vollständig ist.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Schließen'),
                  ),
                ],
              ),
            );
          }
        } catch (_) {
          throw StateError('Datei, Passwort oder Signatur ungültig.');
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Die Sicherungsdatei konnte nicht geöffnet werden.',
        );
      }
    }
  }

  Widget _backupSection() => _section('Zentrale Registry-Sicherung', [
    const Text(
      'Eine verschlüsselte, serverseitig signierte Momentaufnahme aller vergebenen Plätze. '
      'Enthält E-Mail-Adressen, Freigaben und gegebenenfalls Konto-IDs, aber keine privaten Schlüssel, Zugangstoken oder Schuldaten. '
      'Bewahre die Datei getrennt und geschützt auf. Die Prüfung verändert keine zentrale Freigabe.',
    ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        OutlinedButton.icon(
          onPressed: _busy || !_ready || !_registryConfirmed
              ? null
              : _exportRegistry,
          icon: const Icon(Icons.archive_outlined),
          label: const Text('Verschlüsselte Sicherung erstellen'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _verifyRegistry,
          icon: const Icon(Icons.verified_outlined),
          label: const Text('Sicherung offline prüfen'),
        ),
      ],
    ),
  ]);

  Future<void> _forgetLegacy(IssuedAccess record) async {
    if (_busy || !_ready || !_registryConfirmed) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lokale Alt-Einladung löschen?'),
        content: Text(
          'Der alte Eintrag für ${record.email} wird nur auf diesem Gerät entfernt. '
          'Eine bestehende zentrale Freigabe und bereits ausgestellte Codes bleiben unverändert. '
          'Übernimm eine weiterhin benötigte Alt-Einladung zuerst zentral.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Lokal löschen'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    await _perform(() async {
      try {
        final removed = await widget.access.forgetLocalLegacy(
          widget.admin,
          record,
        );
        if (mounted) {
          _message(
            removed
                ? 'Lokale Alt-Einladung gelöscht.'
                : 'Lokaler Eintrag nicht mehr vorhanden.',
          );
        }
      } finally {
        if (mounted) await _refresh();
      }
    });
  }

  Widget _legacySection() {
    final pending = _pendingLegacy;
    return _section('Bisherige Einladungen übernehmen', [
      if (_legacyError != null)
        Text(_legacyError!)
      else if (!_registryConfirmed)
        const Text('Zentrale Liste zuerst bestätigen.')
      else if (pending.isEmpty)
        Text(
          _consumed == 0
              ? 'Die erste Alt-Einladung muss auf ihrem ursprünglichen Ausstellungsgerät übernommen werden.'
              : 'Keine offenen gültigen Alt-Einladungen auf diesem Gerät.',
        ),
      for (final record in _legacy)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(record.email, overflow: TextOverflow.ellipsis),
          subtitle: Text('Gültig bis ${_date(record.expiresAt)}'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pending.contains(record))
                IconButton(
                  key: ValueKey('legacy-migrate-${pending.indexOf(record)}'),
                  tooltip: 'Zentral übernehmen',
                  onPressed: _busy || !_ready || !_registryConfirmed
                      ? null
                      : () => _migrate(record),
                  icon: const Icon(Icons.cloud_upload_outlined),
                ),
              IconButton(
                tooltip: 'Lokale Alt-Einladung löschen',
                onPressed: _busy || !_ready || !_registryConfirmed
                    ? null
                    : () => _forgetLegacy(record),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      const Text(
        'Die Übernahme erhält den lokalen Eintrag. Lokales Löschen ist eine separate Aktion.',
      ),
    ]);
  }

  Future<void> _eraseCentral(IssuedAccess record) async {
    if (_busy || !_ready || !_registryConfirmed) return;
    final revision = _approvalRevision;
    final accountMode = AccessControl.accountAdmissionEnabled;
    if (accountMode && revision == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          accountMode ? 'Zugriff entfernen?' : 'Empfängerdatensatz löschen?',
        ),
        content: Text(
          accountMode
              ? 'Zugriff für ${record.email} entfernen? Eine bereits zwischengespeicherte Freigabe kann noch bis zu 24 Stunden gelten.'
              : 'Die zentrale E-Mail-Adresse und der Freigabecode für ${record.email} werden gelöscht. '
                    'Der Pilotplatz bleibt belegt. Bereits ausgestellte Offline-Codes bleiben bis zum Ablauf gültig. '
                    'Lokale Alt-Einladungen und Sicherungskopien müssen separat geprüft und gegebenenfalls gelöscht werden. '
                    'Neue Freigaben sind danach für fünf Minuten gesperrt.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              accountMode ? 'Zugriff entfernen' : 'Datensatz löschen',
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    await _perform(() async {
      try {
        final erased = accountMode
            ? await widget.access.revokeAccount(
                widget.admin,
                record.email,
                revision!,
              )
            : await widget.access.eraseCentralLicense(widget.admin, record);
        if (mounted) {
          _message(
            erased
                ? (accountMode
                      ? 'Zugriff entfernt.'
                      : 'Zentraler Datensatz gelöscht.')
                : 'Datensatz nicht mehr vorhanden.',
          );
        }
      } finally {
        if (mounted) await _refresh();
      }
    });
  }

  Widget _issuedSection() {
    return _section(
      AccessControl.accountAdmissionEnabled
          ? 'Freigegebene Benutzer'
          : 'Ausgestellte Einladungen',
      [
        if (!_registryConfirmed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _refreshing
                  ? 'Einladungsliste wird geprüft ...'
                  : 'Einladungsliste nicht bestätigt. Bitte aktualisieren.',
            ),
          )
        else if (_issued.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Keine gespeicherten Empfängerdatensätze.'),
          ),

        for (final record in _issued)
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                (AccessControl.accountAdmissionEnabled
                        ? (record.approved &&
                              (!AccessControl.directoryAdmissionEnabled ||
                                  record.objectId != null))
                        : record.expiresAt.isAfter(DateTime.now().toUtc()))
                    ? Icons.verified_user_outlined
                    : Icons.event_busy_outlined,
              ),
              title: Text(record.email, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                AccessControl.accountAdmissionEnabled
                    ? (record.approved
                          ? (AccessControl.directoryAdmissionEnabled &&
                                    record.objectId == null
                                ? 'Kontozuordnung ausstehend'
                                : 'Dauerhaft freigegeben')
                          : 'Nicht freigegeben')
                    : 'Gültig bis ${_date(record.expiresAt)}',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!AccessControl.accountAdmissionEnabled)
                    IconButton(
                      tooltip: 'Einladung anzeigen',
                      onPressed: () => _showLicense(record),
                      icon: const Icon(Icons.content_copy_outlined),
                    ),
                  if (AccessControl.directoryAdmissionEnabled &&
                      record.approved &&
                      record.objectId == null)
                    IconButton(
                      tooltip: 'Konto zuordnen',
                      onPressed:
                          _busy ||
                              !_ready ||
                              !_registryConfirmed ||
                              !_centralReadyForNewIssue
                          ? null
                          : () {
                              _emailController.text = record.email;
                              _issue();
                            },
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                    ),
                  if (AccessControl.centralAuthorityEnabled)
                    IconButton(
                      tooltip: AccessControl.accountAdmissionEnabled
                          ? 'Zugriff entfernen'
                          : 'Empfängerdatensatz löschen',
                      onPressed: _busy || !_ready || !_registryConfirmed
                          ? null
                          : () => _eraseCentral(record),
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ),
          ),

        const SizedBox(height: 14),
        Text(
          AccessControl.accountAdmissionEnabled
              ? 'Die Freigaben gelten auf allen Geräten.'
              : AccessControl.centralAuthorityEnabled
              ? 'Die bestätigte Liste gilt geräteübergreifend. '
                    'Bereits ausgestellte Offline-Lizenzen können derzeit '
                    'nicht sofort widerrufen werden.'
              : 'Diese Liste liegt nur auf deinem '
                    'Admin-Gerät. Bereits ausgestellte '
                    'Offline-Lizenzen können derzeit '
                    'nicht sofort widerrufen werden.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Rollenpruefung bleibt auch bei einem
    // direkten Aufruf des Panels aktiv.
    if (!AccessControl.isAdmin(widget.admin)) {
      return const Scaffold(body: Center(child: Text('Zugriff verweigert.')));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('JStudios Admin Panel'),
        leading: IconButton(
          tooltip: 'Zurück zum Skolary',
          onPressed: widget.onClose,
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            tooltip: 'Einladungsliste aktualisieren',
            onPressed: _busy || _refreshing ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 950),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  const Icon(Icons.admin_panel_settings_outlined, size: 36),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Benutzerverwaltung',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 4),
                        Text('Administrator: ${widget.admin.email}'),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: _metric(
                      'Belegte Pilotplätze',
                      _registryConfirmed ? '$_consumed' : '—',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _metric(
                      AccessControl.centralAuthorityEnabled
                          ? 'Globales Freigabelimit'
                          : 'Lokales Freigabelimit',
                      '${AccessControl.maximumUsers}',
                    ),
                  ),
                ],
              ),

              if (_error != null) ...[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: SelectableText(
                      _error!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 18),
              _keySection(),

              const SizedBox(height: 16),
              _invitationSection(),

              if (AccessControl.centralAuthorityEnabled) ...[
                const SizedBox(height: 16),
                _legacySection(),
                const SizedBox(height: 16),
                _backupSection(),
              ],

              const SizedBox(height: 16),
              _issuedSection(),

              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
