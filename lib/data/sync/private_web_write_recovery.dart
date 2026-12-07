import 'dart:convert';
import 'dart:typed_data';

import '../../core/microsoft_user.dart';
import '../../domain/backup/school_backup_codec.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import 'pending_write.dart';

typedef PrivateWebRecoveryReader =
    Future<({String intent, String local, String cloud})?> Function();

enum PrivateWebRecoverySnapshot { localBefore, cloudBefore, proposed }

/// Read-only, session-bound recovery review. Export never clears the journal.
class PrivateWebWriteRecoveryReview {
  const PrivateWebWriteRecoveryReview._(
    this.observation,
    this.hasPreviousCloud,
    this._export,
  );
  final PendingWriteObservation observation;
  final bool hasPreviousCloud;
  final Future<Uint8List> Function(PrivateWebRecoverySnapshot, String) _export;
  Future<Uint8List> export(
    PrivateWebRecoverySnapshot source,
    String password,
  ) => _export(source, password);

  static Future<PrivateWebWriteRecoveryReview?> inspect({
    required MicrosoftUser user,
    required PrivateWebRecoveryReader read,
    required bool Function() sessionActive,
    required Future<void> Function(JStudiosV080Snapshot) validate,
    required String? remoteId,
    required String? remoteEtag,
    required String? remoteContent,
  }) async {
    void requireActive() {
      if (!sessionActive()) throw StateError('Recovery session ended.');
    }

    requireActive();
    final saved = await read();
    requireActive();
    if (saved == null) return null;
    final initial = _decode(user, saved);
    final observation = initial.intent.observe(
      id: remoteId,
      etag: remoteEtag,
      content: remoteContent,
    );
    final proof = _proof(saved);
    return PrivateWebWriteRecoveryReview._(observation, initial.cloud != null, (
      source,
      password,
    ) async {
      requireActive();
      final fresh = await read();
      requireActive();
      if (fresh == null || _proof(fresh) != proof) {
        throw StateError('Recovery review changed.');
      }
      final snapshots = _decode(user, fresh);
      final selected = switch (source) {
        PrivateWebRecoverySnapshot.localBefore => snapshots.local,
        PrivateWebRecoverySnapshot.cloudBefore => snapshots.cloud,
        PrivateWebRecoverySnapshot.proposed => snapshots.proposed,
      };
      if (selected == null) throw StateError('No previous cloud snapshot.');
      await validate(selected);
      requireActive();
      final bytes = await SchoolBackupCodec().encode(
        snapshot: selected,
        accountScope: JStudiosSchoolRepository.scopedFileName(
          user.tenantId,
          user.id,
        ),
        password: password,
        createdAt: snapshots.writtenAt,
      );
      requireActive();
      final last = await read();
      requireActive();
      if (last == null || _proof(last) != proof) {
        throw StateError('Recovery review changed.');
      }
      return bytes;
    });
  }

  static String _proof(({String intent, String local, String cloud}) saved) =>
      PendingWriteIntent.digest(
        jsonEncode([
          PendingWriteIntent.digest(saved.intent),
          PendingWriteIntent.digest(saved.local),
          PendingWriteIntent.digest(saved.cloud),
        ]),
      );

  static ({
    PendingWriteIntent intent,
    JStudiosV080Snapshot local,
    JStudiosV080Snapshot? cloud,
    JStudiosV080Snapshot proposed,
    DateTime writtenAt,
  })
  _decode(
    MicrosoftUser user,
    ({String intent, String local, String cloud}) saved,
  ) {
    final school = JStudiosSchoolRepository.scopedFileName(
      user.tenantId,
      user.id,
    );
    final scope = RegExp(r'^school_([a-f0-9]{64})\.sqlite$')
        .firstMatch(school)!
        .group(1)!;
    final intent = PendingWriteIntent.parse(saved.intent, scope);
    final tables = JStudiosSchoolRepository.syncTables.toSet();
    JStudiosV080CloudDocument parse(String raw) =>
        JStudiosV080CloudDocument.parse(raw, user.tenantId, user.id, tables);
    final proposed = parse(intent.proposed);
    final local = jsonDecode(saved.local);
    if (local is! Map<String, dynamic> ||
        local.length != 2 ||
        !local.containsKey('tables') ||
        local['fingerprint'] !=
            (intent.mergeLocalFingerprint ?? proposed.snapshot.fingerprint)) {
      throw const FormatException('Invalid local recovery.');
    }
    final original = parse(
      jsonEncode({
        'protocol': JStudiosV080Snapshot.schemaVersion,
        'tenantId': user.tenantId,
        'userId': user.id,
        'writer': 'local-recovery',
        'writtenAt': proposed.writtenAt.toUtc().toIso8601String(),
        'fingerprint': local['fingerprint'],
        'tables': local['tables'],
      }),
    );
    final JStudiosV080Snapshot? cloud;
    if (intent.previousDigest == null) {
      if (saved.cloud != 'null') {
        throw const FormatException('Unexpected previous cloud snapshot.');
      }
      cloud = null;
    } else {
      if (PendingWriteIntent.digest(saved.cloud) != intent.previousDigest) {
        throw const FormatException('Invalid previous cloud snapshot.');
      }
      cloud = parse(saved.cloud).snapshot;
    }
    return (
      intent: intent,
      local: original.snapshot,
      cloud: cloud,
      proposed: proposed.snapshot,
      writtenAt: proposed.writtenAt,
    );
  }
}
