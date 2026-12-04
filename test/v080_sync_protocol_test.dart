import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';

void main() {
  final empty = JStudiosV080Snapshot(
    tables: {
      'subjects': <Map<String, Object?>>[],
      'grades': <Map<String, Object?>>[],
    },
  );
  final filled = JStudiosV080Snapshot(
    tables: {
      'subjects': <Map<String, Object?>>[
        {'id': 1, 'name': 'WI'},
      ],
      'grades': <Map<String, Object?>>[],
    },
  );

  test('stable fingerprint ignores row/column insertion order', () {
    final a = JStudiosV080Snapshot(
      tables: {
        'subjects': [
          {'id': 1, 'name': 'WI'},
          {'name': 'Mathe', 'id': 2},
        ],
      },
    );
    final b = JStudiosV080Snapshot(
      tables: {
        'subjects': [
          {'id': 2, 'name': 'Mathe'},
          {'name': 'WI', 'id': 1},
        ],
      },
    );
    expect(a.fingerprint, b.fingerprint);
  });

  test('first device creates cloud; empty next device downloads', () {
    expect(
      JStudiosV080Planner.choose(
        local: filled.fingerprint,
        remote: null,
        base: null,
        localEmpty: false,
      ),
      JStudiosV080Decision.upload,
    );
    expect(
      JStudiosV080Planner.choose(
        local: empty.fingerprint,
        remote: filled.fingerprint,
        base: null,
        localEmpty: true,
      ),
      JStudiosV080Decision.download,
    );
  });

  test('remote-only change downloads; local-only change uploads', () {
    expect(
      JStudiosV080Planner.choose(
        local: empty.fingerprint,
        remote: filled.fingerprint,
        base: empty.fingerprint,
        localEmpty: true,
      ),
      JStudiosV080Decision.download,
    );
    expect(
      JStudiosV080Planner.choose(
        local: filled.fingerprint,
        remote: empty.fingerprint,
        base: empty.fingerprint,
        localEmpty: false,
      ),
      JStudiosV080Decision.upload,
    );
  });

  test('two nonempty first-use data sets never overwrite each other', () {
    expect(
      JStudiosV080Planner.choose(
        local: empty.fingerprint,
        remote: filled.fingerprint,
        base: null,
        localEmpty: false,
      ),
      JStudiosV080Decision.conflict,
    );
  });

  test('both sides edited: conflict, missing remote with base: conflict', () {
    expect(
      JStudiosV080Planner.choose(
        local: 'local-new',
        remote: 'remote-new',
        base: 'shared-old',
        localEmpty: false,
      ),
      JStudiosV080Decision.conflict,
    );
    expect(
      JStudiosV080Planner.choose(
        local: filled.fingerprint,
        remote: null,
        base: empty.fingerprint,
        localEmpty: false,
      ),
      JStudiosV080Decision.conflict,
    );
  });

  test('cloud envelope validates identity and fingerprint', () {
    final document = JStudiosV080CloudDocument(
      tenantId: 'tenant',
      userId: 'user',
      snapshot: filled,
      writer: 'device-a',
      writtenAt: DateTime.utc(2026, 11, 12),
    );
    final encoded = document.toJson();
    expect(
      JStudiosV080CloudDocument.parse(encoded, 'tenant', 'user', {
        'subjects',
        'grades',
      }).snapshot.fingerprint,
      filled.fingerprint,
    );
    expect(
      () => JStudiosV080CloudDocument.parse(encoded, 'tenant', 'different', {
        'subjects',
        'grades',
      }),
      throwsFormatException,
    );
    expect(
      () => JStudiosV080CloudDocument.parse(
        encoded.replaceFirst('WI', 'WIX'),
        'tenant',
        'user',
        {'subjects', 'grades'},
      ),
      throwsFormatException,
    );
  });
}
