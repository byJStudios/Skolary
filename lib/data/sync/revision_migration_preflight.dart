import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/microsoft_user.dart';
import '../../domain/sync/revision_migration_anchor.dart';
import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import 'graph_client.dart';
import 'revision_migration_guard.dart';

/// Read-only, point-in-time migration inspection. No production transport
/// registration, local import, cloud write, or persisted cutover marker.
class RevisionMigrationPreflight {
  RevisionMigrationPreflight({http.Client? client})
    : _graph = JStudiosV080GraphAppRoot(
        client: client,
        browserSignedUrlsOnly: kIsWeb,
        readOnly: true,
      );
  final JStudiosV080GraphAppRoot _graph;

  Future<RevisionMigrationReview> inspect({
    required MicrosoftUser user,
    required JStudiosSchoolRepository repository,
    required Future<String> Function() tokenProvider,
    required bool Function() active,
    required Future<bool> Function() pendingLegacyWrite,
    RevisionMigrationAnchor? previous,
  }) async {
    const blocked = RevisionMigrationReview(RevisionMigrationStatus.blocked);
    if (repository.accountScope !=
            JStudiosSchoolRepository.scopedFileName(user.tenantId, user.id) ||
        !active()) {
      return blocked;
    }
    try {
      if (await pendingLegacyWrite()) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.pendingLegacyWrite,
        );
      }
      final local = JStudiosV080Snapshot(
        tables: await repository.exportSyncTables(),
      );
      final token = await tokenProvider();
      if (token.isEmpty || !active()) return blocked;
      final initial = await _graph.read(token, forceFresh: true);
      if (!active()) return blocked;
      final file = initial.file;
      final review = RevisionMigrationReview.compare(
        tenant: user.tenantId,
        user: user.id,
        local: local,
        itemId: file?.id,
        etag: file?.etag,
        legacyRaw: file?.content,
        pendingLegacyWrite: await pendingLegacyWrite(),
        previous: previous,
      );
      if (review.status != RevisionMigrationStatus.readyForReview) {
        return review;
      }
      await repository.validateBackupTables(
        review.root!.document.snapshot.tables,
        expectedLocalFingerprint: local.fingerprint,
      );
      if (!active()) return blocked;
      final latest = await _graph.read(token, forceFresh: true);
      final fresh = latest.file;
      if (fresh == null ||
          initial.rootId != latest.rootId ||
          !review.anchor!.matches(
            itemId: fresh.id,
            etag: fresh.etag,
            raw: fresh.content,
          )) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.legacyChanged,
        );
      }
      if (await pendingLegacyWrite()) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.pendingLegacyWrite,
        );
      }
      if (JStudiosV080Snapshot(tables: await repository.exportSyncTables())
              .fingerprint !=
          local.fingerprint) {
        return const RevisionMigrationReview(
          RevisionMigrationStatus.localDiverged,
        );
      }
      return active() ? review : blocked;
    } catch (_) {
      return blocked;
    }
  }

  Future<LegacyVersion?> readVersion(String token) async {
    final result = await _graph.read(token, forceFresh: true);
    final file = result.file;
    return file == null
        ? null
        : (itemId: file.id, etag: file.etag, raw: file.content);
  }

  void dispose() => _graph.dispose();
}
