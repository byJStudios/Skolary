import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Snapshot protocol for the first, deliberately conservative OneDrive sync.
/// Data is account-scoped. No client is allowed to silently resolve a conflict.
class JStudiosV080Snapshot {
  JStudiosV080Snapshot({
    required Map<String, List<Map<String, Object?>>> tables,
  }) : tables = Map<String, List<Map<String, Object?>>>.unmodifiable({
         for (final entry in tables.entries)
           entry.key: List<Map<String, Object?>>.unmodifiable(
             entry.value.map(Map<String, Object?>.unmodifiable),
           ),
       });

  final Map<String, List<Map<String, Object?>>> tables;

  static const schemaVersion = 1;

  static List<Map<String, Object?>> _sortedRows(
    List<Map<String, Object?>> rows,
  ) {
    final encoded = <(String, Map<String, Object?>)>[];
    for (final row in rows) {
      final ordered = Map<String, Object?>.unmodifiable({
        for (final key in (row.keys.toList()..sort())) key: row[key],
      });
      encoded.add((jsonEncode(ordered), ordered));
    }
    encoded.sort((a, b) => a.$1.compareTo(b.$1));
    return List<Map<String, Object?>>.unmodifiable(
      encoded.map((row) => row.$2),
    );
  }

  // Same canonical JSON and fingerprint as RC1–RC3. Each immutable snapshot
  // sorts/encodes once instead of recalculating at every comparison.
  late final Map<String, Object?> canonicalTables =
      Map<String, Object?>.unmodifiable({
        for (final table in (tables.keys.toList()..sort()))
          table: _sortedRows(tables[table]!),
      });

  late final String fingerprint = sha256
      .convert(utf8.encode(jsonEncode(canonicalTables)))
      .toString();

  bool get isEmpty => tables.values.every((rows) => rows.isEmpty);
}

class JStudiosV080CloudDocument {
  JStudiosV080CloudDocument({
    required this.tenantId,
    required this.userId,
    required this.snapshot,
    required this.writer,
    required this.writtenAt,
  });

  final String tenantId;
  final String userId;
  final JStudiosV080Snapshot snapshot;
  final String writer;
  final DateTime writtenAt;

  String toJson() => jsonEncode({
    'protocol': JStudiosV080Snapshot.schemaVersion,
    'tenantId': tenantId,
    'userId': userId,
    'writer': writer,
    'writtenAt': writtenAt.toUtc().toIso8601String(),
    'fingerprint': snapshot.fingerprint,
    'tables': snapshot.canonicalTables,
  });

  static JStudiosV080CloudDocument parse(
    String json,
    String expectedTenant,
    String expectedUser,
    Set<String> expectedTables,
  ) {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic> || decoded['protocol'] != 1) {
      throw const FormatException('Unbekanntes Cloud-Datenformat.');
    }
    if (decoded['tenantId'] != expectedTenant ||
        decoded['userId'] != expectedUser) {
      throw const FormatException(
        'Cloud-Daten gehören zu einem anderen Konto.',
      );
    }
    final rawTables = decoded['tables'];
    if (rawTables is! Map<String, dynamic> ||
        rawTables.keys.toSet().difference(expectedTables).isNotEmpty ||
        expectedTables.difference(rawTables.keys.toSet()).isNotEmpty) {
      throw const FormatException(
        'Unvollständiges oder fremdes Tabellenschema.',
      );
    }
    final parsed = <String, List<Map<String, Object?>>>{};
    for (final name in expectedTables) {
      final rawRows = rawTables[name];
      if (rawRows is! List) {
        throw const FormatException('Ungültige Tabellenzeilen.');
      }
      parsed[name] = rawRows
          .map((row) {
            if (row is! Map<String, dynamic>) {
              throw const FormatException('Ungültige Datenbankzeile.');
            }
            for (final value in row.values) {
              if (value != null && value is! String && value is! num) {
                throw const FormatException('Unzulässiger Tabellenwert.');
              }
            }
            return Map<String, Object?>.from(row);
          })
          .toList(growable: false);
    }
    final snapshot = JStudiosV080Snapshot(tables: parsed);
    if (snapshot.fingerprint != decoded['fingerprint']) {
      throw const FormatException('Cloud-Prüfsumme stimmt nicht.');
    }
    final writer = decoded['writer'];
    final date = decoded['writtenAt'];
    if (writer is! String || date is! String) {
      throw const FormatException('Unvollständige Cloud-Metadaten.');
    }
    return JStudiosV080CloudDocument(
      tenantId: expectedTenant,
      userId: expectedUser,
      snapshot: snapshot,
      writer: writer,
      writtenAt: DateTime.parse(date),
    );
  }
}

enum JStudiosV080Decision { current, upload, download, conflict }

/// Conservative, deterministic three-way comparison. `base` is the snapshot
/// that *this device* last successfully exchanged with the cloud.
class JStudiosV080Planner {
  static JStudiosV080Decision choose({
    required String local,
    required String? remote,
    required String? base,
    required bool localEmpty,
  }) {
    if (remote == null) {
      // A previously synchronized remote that suddenly disappears could have
      // been deleted: never recreate it without investigating.
      return base == null
          ? JStudiosV080Decision.upload
          : JStudiosV080Decision.conflict;
    }
    if (remote == local) {
      return JStudiosV080Decision.current;
    }
    if (base == null) {
      return localEmpty
          ? JStudiosV080Decision.download
          : JStudiosV080Decision.conflict;
    }
    if (local == base) {
      return JStudiosV080Decision.download;
    }
    if (remote == base) {
      return JStudiosV080Decision.upload;
    }
    return JStudiosV080Decision.conflict;
  }
}
