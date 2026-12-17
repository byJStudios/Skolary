// SPDX-License-Identifier: GPL-3.0-only
// GPLv3 section 7 terms for JStudios-owned contributions: see NOTICE.md.

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/microsoft_auth.dart';
import '../data/storage/profile_sync_journal.dart';
import '../data/sync/profile_sync_service.dart';
import '../data/sync/profile_sync_session.dart';
import '../domain/sync/profile_document.dart';
import '../features/profile/profile_conflict_dialog.dart';
import '../features/profile/profile_editor.dart';
import 'signature_cas_probe_main.dart' show VolatileProbeSession;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb ||
      !const bool.fromEnvironment('SKOLARY_PROFILE_WEB_OWNER_TEST') ||
      Uri.base.origin != 'http://localhost:8765' ||
      Uri.base.path != '/') {
    throw StateError('Local owner test only');
  }
  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Skolary | Profiltest',
      home: _Page(),
    ),
  );
}

// No new production profile can be created from this isolated browser
// acceptance fixture, even if a formerly existing file is deleted.
final class _ExistingProfileOnly implements ProfileTransport {
  _ExistingProfileOnly(this.inner);
  final ProfileTransport inner;
  @override
  Future<ProfileRemote?> read() => inner.read();
  @override
  Future<ProfileRemote> commit(ProfileRemote? expected, String raw) {
    if (expected == null) throw StateError('Existing profile required');
    return inner.commit(expected, raw);
  }

  @override
  void close() => inner.close();
}

class _Page extends StatefulWidget {
  const _Page();
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _auth = MicrosoftAuthService(sessionStore: VolatileProbeSession());
  ProfileSyncSession? _session;
  bool _busy = false;
  bool _online = false;
  bool _opening = false;
  bool _loadedLocal = false;
  bool _checked = false;
  String? _error;

  Future<void> _open() async {
    if (_busy || _session != null) return;
    setState(() {
      _busy = true;
      _opening = true;
      _error = null;
    });
    try {
      final user =
          await _auth.restoreSession() ??
          await _auth.signIn(connectOneDrive: true);
      bool active() => mounted && (_opening || _session != null);
      // Verify owner identity before inspecting any local journal.
      final guard = await _auth.openOwnerProfileWebTest(user, active: active);
      final account = ProfileDocument.accountFor(user);
      final journal = ProfileSyncJournal();
      late ProfileDocument seed;
      try {
        await journal.transaction(account, () async {
          final existing = await journal.load(account);
          _loadedLocal = existing != null;
          if (existing != null) {
            seed = existing.draft;
          } else {
            final remote = await guard.read();
            if (remote == null) throw StateError('No existing cloud profile');
            seed = ProfileDocument.decode(remote.raw, account);
            if (!active()) throw StateError('Test ended');
            await journal.save(
              ProfileJournalState(
                base: seed,
                draft: seed,
                cloudEstablished: true,
              ),
            );
          }
        });
      } finally {
        guard.close();
      }
      final session = await ProfileSyncSession.open(
        user: user,
        legacy: seed,
        journal: journal,
        workspaceActive: active,
        cloudAllowed: () => _online,
        openTransport: (admitted) async => _ExistingProfileOnly(
          await _auth.openOwnerProfileWebTest(user, active: admitted),
        ),
      );
      if (!mounted) {
        session.dispose();
        return;
      }
      _session = session;
      session.addListener(_changed);
      // No automatic cloud sync on startup: show persisted image before
      // any new Graph profile read, then let the owner explicitly sync.
      session.start();
    } catch (_) {
      if (mounted) {
        _error = 'Profiltest nicht verfügbar. Keine Daten zurückgesetzt.';
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _opening = false;
        });
      }
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _sync() async {
    final session = _session;
    if (session == null || _busy) return;
    setState(() {
      _busy = true;
      _online = true;
      _checked = false;
    });
    await session.synchronize();
    if (mounted) {
      setState(() {
        _busy = false;
        _checked =
            !session.pending &&
            !session.remoteMissing &&
            session.state.conflicts.isEmpty;
      });
    }
  }

  Future<void> _edit() async {
    final session = _session;
    if (session == null || _busy || session.remoteMissing) return;
    if (session.state.conflicts.isNotEmpty) {
      final snapshot = session.state.encode();
      final keep = await showDialog<Set<ProfileField>>(
        context: context,
        builder: (_) => ProfileConflictDialog(
          local: session.state.draft,
          remote: session.state.conflictRemote!,
          fields: session.state.conflicts,
          language: 'de',
        ),
      );
      if (keep != null && mounted && identical(_session, session)) {
        try {
          await session.resolve(keep, expected: snapshot);
        } catch (_) {
          if (mounted) {
            setState(
              () => _error = 'Konflikt wurde zwischenzeitlich geändert.',
            );
          }
        }
      }
      return;
    }
    final base = session.state.draft;
    await showDialog<ProfileEditResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => JStudiosProfileEditor(
        profile: base.profile,
        initialPhoto: base.photo,
        cloudProfile: true,
        syncPending: session.pending,
        onSave: (result) async {
          if (!mounted || !identical(_session, session)) {
            throw StateError('Test ended');
          }
          await session.edit(
            base,
            ProfileDocument(
              account: base.account,
              profile: result.profile,
              photo: result.photoChanged ? result.photo : base.photo,
            ),
          );
        },
      ),
    );
  }

  Future<void> _exit() async {
    if (_busy) return;
    final session = _session;
    setState(() {
      _session = null;
      _online = false;
      _checked = false;
      _busy = true;
    });
    session?.dispose();
    try {
      await _auth.signOut();
    } catch (_) {
      if (mounted) _error = 'Abmeldung nicht bestätigt.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final doc = session?.state.draft;
    final photo = doc?.photo;
    return Scaffold(
      appBar: AppBar(title: const Text('Skolary – privater Web-Profiltest')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Echtes Owner-Profil, isolierter Browser. Keine Schuldaten. Änderungen nur über den Profil-Editor.',
                ),
                const SizedBox(height: 16),
                if (doc == null)
                  FilledButton(
                    onPressed: _busy ? null : _open,
                    child: const Text(
                      'Microsoft-Anmeldung / lokales Profil öffnen',
                    ),
                  )
                else ...[
                  Center(
                    child: CircleAvatar(
                      radius: 56,
                      backgroundImage: photo == null
                          ? null
                          : MemoryImage(photo),
                      child: photo == null
                          ? const Icon(Icons.person, size: 44)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    doc.profile.displayName,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text(doc.profile.biography),
                  Text(doc.profile.country),
                  const SizedBox(height: 12),
                  Text(
                    _loadedLocal
                        ? 'Profil aus dauerhaftem Browserspeicher geladen'
                        : 'Profil aus OneDrive geladen und lokal gespeichert',
                  ),
                  Text(
                    session!.state.conflicts.isNotEmpty
                        ? 'Konflikt – Auswahl erforderlich'
                        : session.remoteMissing
                        ? 'Cloud-Profil fehlt – keine automatische Neuanlage'
                        : session.pending
                        ? 'Änderungen ausstehend'
                        : _checked
                        ? 'OneDrive-Abgleich bestätigt'
                        : 'Lokaler Stand – Abgleich noch nicht angefordert',
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _sync,
                    child: const Text('Mit OneDrive synchronisieren'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _edit,
                    child: const Text('Profil bearbeiten / Konflikt lösen'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _online = false;
                            _checked = false;
                          }),
                    child: const Text(
                      'Cloud-Abgleich pausieren (Offline-Test)',
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _exit,
                    child: const Text('Abmelden'),
                  ),
                ],
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) Text(_error!),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
