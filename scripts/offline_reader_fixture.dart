import 'dart:io';

import 'package:schul_manager_2/domain/backup/school_backup_codec.dart';
import 'package:schul_manager_2/domain/sync/snapshot_protocol.dart';
import 'package:schul_manager_2/data/backup/offline_backup_reader.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    throw ArgumentError('New fixture output directory required.');
  }
  final dir = Directory(args.single);
  if (await dir.exists()) throw StateError('Fixture output exists.');
  await dir.create(recursive: true);
  final tables = <String, List<Map<String, Object?>>>{
    for (final table in [
      'subjects',
      'grades',
      'report_grades',
      'attendance',
      'school_schedule_templates',
      'school_schedule_days',
      'school_schedule_overrides',
      'school_schedule_week_versions',
      'school_schedule_history',
      'school_subject_defaults',
      'school_subject_labels',
      'school_subject_colors',
      'school_absence_intervals',
      'school_assessments',
    ])
      table: [],
  };
  tables['subjects']!.add({
    'id': 1,
    'name': 'Fixture - unicode: \u00e4\u00df \u2764',
    'created_at': '2026-11-27T00:00:00Z',
    'category': 'regular',
  });
  tables['grades']!.add({
    'id': 1,
    'subject_id': 1,
    'grade_tenths': 17,
    'weight': 2,
    'kind': 'written',
    'note': 'fixture\n"quote"',
  });
  final bytes = await SchoolBackupCodec().encode(
    snapshot: JStudiosV080Snapshot(tables: tables),
    accountScope: 'school_${List.filled(64, 'a').join()}.sqlite',
    password: 'Synthetic reader fixture password',
    createdAt: DateTime.utc(2026, 11, 27),
  );
  await File('${dir.path}/synthetic.skolarybackup')
      .writeAsBytes(bytes, flush: true);
  await File('${dir.path}/open-encrypted-backup.html')
      .writeAsString(offlineBackupReaderHtml, flush: true);
  stdout.writeln('OFFLINE_READER_FIXTURE_OK');
}
