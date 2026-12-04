import 'dart:typed_data';

import '../../domain/backup/school_backup_codec.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import 'school_portable_export.dart';

class SchoolRestorePlan {
  SchoolRestorePlan._(this._owner, this._incoming, this._current);
  final SchoolBackupService _owner;
  final JStudiosV080CloudDocument _incoming;
  final JStudiosV080Snapshot _current;

  DateTime get createdAt => _incoming.writtenAt;
  bool get requiresRescue =>
      !_current.isEmpty &&
      _current.fingerprint != _incoming.snapshot.fingerprint;
  int get incomingRows =>
      _incoming.snapshot.tables.values.fold(0, (n, rows) => n + rows.length);
  int get currentRows =>
      _current.tables.values.fold(0, (n, rows) => n + rows.length);
  String get currentFingerprint => _current.fingerprint;
  bool get unchanged => _current.fingerprint == _incoming.snapshot.fingerprint;
}

/// Local backups only. No cloud calls, no tokens, no settings or signatures.
class SchoolBackupService {
  SchoolBackupService(this.repository, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final JStudiosSchoolRepository repository;
  final DateTime Function() _clock;
  final _codec = SchoolBackupCodec();
  Set<String> get _tables => JStudiosSchoolRepository.syncTables.toSet();

  Future<JStudiosV080Snapshot> _snapshot() async =>
      JStudiosV080Snapshot(tables: await repository.exportSyncTables());

  Future<Uint8List> exportPortable() async =>
      SchoolPortableExport.encode(await _snapshot(), _clock());

  Future<Uint8List> export(String password) async => _codec.encode(
    snapshot: await _snapshot(),
    accountScope: repository.accountScope,
    password: password,
    createdAt: _clock(),
  );

  /// Authenticate an independently saved file and compare the exact
  /// local snapshot. No import, journal update, or network request.
  Future<bool> matchesCurrent(Uint8List bytes, String password) async {
    final incoming = await _codec.decode(
      bytes: bytes,
      accountScope: repository.accountScope,
      password: password,
      expectedTables: _tables,
    );
    return incoming.snapshot.fingerprint == (await _snapshot()).fingerprint;
  }

  Future<SchoolRestorePlan> prepare(Uint8List bytes, String password) async {
    final incoming = await _codec.decode(
      bytes: bytes,
      accountScope: repository.accountScope,
      password: password,
      expectedTables: _tables,
    );
    final current = await _snapshot();
    await repository.validateBackupTables(
      incoming.snapshot.tables,
      expectedLocalFingerprint: current.fingerprint,
    );
    return SchoolRestorePlan._(this, incoming, current);
  }

  /// A file selected again by the user must decode to the exact pre-restore
  /// snapshot. A mere download initiation is not proof of a recovery file.
  Future<void> restore(
    SchoolRestorePlan plan, {
    Uint8List? rescue,
    String? rescuePassword,
  }) async {
    if (!identical(plan._owner, this)) {
      throw StateError('Restore plan belongs to another workspace.');
    }
    if (plan.unchanged) return;
    if (plan.requiresRescue) {
      if (rescue == null || rescuePassword == null) {
        throw StateError('Verified recovery backup required.');
      }
      final recovery = await _codec.decode(
        bytes: rescue,
        accountScope: repository.accountScope,
        password: rescuePassword,
        expectedTables: _tables,
      );
      if (recovery.snapshot.fingerprint != plan._current.fingerprint) {
        throw StateError('Recovery backup is not the current workspace.');
      }
    }
    await repository.importSyncTables(
      plan._incoming.snapshot.tables,
      expectedLocalFingerprint: plan._current.fingerprint,
    );
  }
}
