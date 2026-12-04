import 'package:flutter_test/flutter_test.dart';
import 'package:schul_manager_2/domain/sync/snapshot_merge.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';

JStudiosV080Snapshot snapshot({
  List<Map<String, Object?>> subjects = const [],
  List<Map<String, Object?>> grades = const [],
}) => JStudiosV080Snapshot(
  tables: {
    for (final name in JStudiosV080SafeMerger.keys.keys)
      name: name == 'subjects'
          ? subjects
          : name == 'grades'
          ? grades
          : [],
  },
);

void main() {
  final base = snapshot(
    subjects: [
      {'id': 1, 'name': 'WI', 'category': 'regular'},
    ],
  );

  test('Independent edits in different rows merge; neither is discarded', () {
    final local = snapshot(
      subjects: [
        {'id': 1, 'name': 'Wirtschaftsinformatik', 'category': 'regular'},
      ],
    );
    final cloud = snapshot(
      subjects: [
        {'id': 1, 'name': 'WI', 'category': 'regular'},
      ],
      grades: [
        {'id': 77, 'subject_id': 1, 'grade_tenths': 10},
      ],
    );
    final merged = JStudiosV080SafeMerger.tryMerge(
      base: base,
      local: local,
      cloud: cloud,
    );
    expect(merged, isNotNull);
    expect(merged!.tables['subjects']!.single['name'], 'Wirtschaftsinformatik');
    expect(merged.tables['grades']!.single['id'], 77);
  });

  test('Conflicting edits of the same primary key are never guessed', () {
    final local = snapshot(
      subjects: [
        {'id': 1, 'name': 'WI A', 'category': 'regular'},
      ],
    );
    final cloud = snapshot(
      subjects: [
        {'id': 1, 'name': 'WI B', 'category': 'regular'},
      ],
    );
    expect(
      JStudiosV080SafeMerger.tryMerge(base: base, local: local, cloud: cloud),
      isNull,
    );
  });

  test('Independent new rows with the same auto ID cannot be merged', () {
    final empty = snapshot();
    final local = snapshot(
      subjects: [
        {'id': 1, 'name': 'Mathe'},
      ],
    );
    final cloud = snapshot(
      subjects: [
        {'id': 1, 'name': 'Englisch'},
      ],
    );
    expect(
      JStudiosV080SafeMerger.tryMerge(base: empty, local: local, cloud: cloud),
      isNull,
    );
  });

  test('Deletion versus edit of the same row is a conflict', () {
    final local = snapshot();
    final cloud = snapshot(
      subjects: [
        {'id': 1, 'name': 'Neu', 'category': 'regular'},
      ],
    );
    expect(
      JStudiosV080SafeMerger.tryMerge(base: base, local: local, cloud: cloud),
      isNull,
    );
  });

  test('Missing verified ancestor prevents automatic merge', () {
    expect(
      JStudiosV080SafeMerger.tryMerge(
        base: null,
        local: snapshot(),
        cloud: snapshot(),
      ),
      isNull,
    );
  });
}
