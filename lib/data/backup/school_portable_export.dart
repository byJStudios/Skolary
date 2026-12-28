import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../domain/sync/snapshot_protocol.dart';
import '../school_repository.dart';
import 'offline_backup_reader.dart';

/// Open local export: JSON is lossless, CSV a spreadsheet-safe view,
/// HTML a self-contained offline reader.
class SchoolPortableExport {
  static const format = 'skolary-portable-school-records-v1';
  static const maxJsonBytes = 16 * 1024 * 1024;
  static const columns = <String, List<String>>{
    'subjects': ['id', 'name', 'created_at', 'category', 'semesters'],
    'grades': [
      'id',
      'subject_id',
      'grade_tenths',
      'weight',
      'kind',
      'created_at',
      'semester',
      'performed_on',
      'note',
    ],
    'report_grades': ['subject_id', 'semester', 'grade', 'entered_at'],
    'attendance': [
      'id',
      'day',
      'lessons',
      'status',
      'kind',
      'semester',
      'note',
      'created_at',
    ],
    'school_schedule_templates': ['id', 'name', 'is_active', 'created_at'],
    'school_schedule_days': ['template_id', 'weekday', 'entries_json'],
    'school_schedule_overrides': ['day', 'entries_json', 'changed_at'],
    'school_schedule_week_versions': [
      'template_id',
      'weekday',
      'effective_from',
      'entries_json',
      'changed_at',
    ],
    'school_schedule_history': [
      'id',
      'day',
      'scope',
      'template_id',
      'before_json',
      'after_json',
      'changed_at',
    ],
    'school_subject_defaults': ['subject_id', 'teacher', 'room'],
    'school_subject_labels': ['subject_id', 'subject_short', 'teacher_short'],
    'school_subject_colors': ['subject_id', 'argb'],
    'school_absence_intervals': [
      'id',
      'day',
      'from_minute',
      'to_minute',
      'covered_json',
      'kind',
      'status',
      'semester',
      'note',
      'created_at',
    ],
    'school_assessments': [
      'id',
      'day',
      'from_minute',
      'to_minute',
      'subject_id',
      'kind',
      'title',
      'notes',
      'semester',
      'created_at',
    ],
  };
  static const _titles = <String, String>{
    'subjects': 'Fächer / Subjects',
    'grades': 'Noten / Grades',
    'report_grades': 'Zeugnisnoten / Report grades',
    'attendance': 'Fehlzeiten (Altbestand) / Legacy attendance',
    'school_schedule_templates': 'Stundenplanvorlagen / Timetable templates',
    'school_schedule_days': 'Wochentage / Weekly schedule',
    'school_schedule_overrides': 'Tagesänderungen / Daily overrides',
    'school_schedule_week_versions':
        'Zeitlich gültige Wochenplaene / Effective weekly schedules',
    'school_schedule_history': 'Stundenplanhistorie / Schedule history',
    'school_subject_defaults': 'Fachvorgaben / Subject defaults',
    'school_subject_labels': 'Fachkürzel / Subject labels',
    'school_subject_colors': 'Fachfarben / Subject colors',
    'school_absence_intervals': 'Minutengenaue Fehlzeiten / Timed absences',
    'school_assessments': 'Arbeiten und Tests / Assessments',
  };

  static String _cell(Object? value) {
    var s = value?.toString() ?? '';
    // Quoting alone does not stop spreadsheet formula evaluation.
    // Preserve exact original values in records.json.
    if (value is String &&
        (RegExp(r'^[\s\x00-\x1f\uFEFF]*[=+\-@]').hasMatch(s) ||
            RegExp(r'^[\t\r\n]').hasMatch(s))) {
      s = "'$s";
    }
    return '"${s.replaceAll('"', '""')}"';
  }

  static String _html(Object? value) =>
      const HtmlEscape().convert(value?.toString() ?? '');

  static Uint8List encode(JStudiosV080Snapshot snapshot, DateTime exportedAt) {
    final tables = snapshot.tables;
    if (tables.length != columns.length ||
        !tables.keys.toSet().containsAll(columns.keys) ||
        !columns.keys.toSet().containsAll(
          JStudiosSchoolRepository.syncTables,
        )) {
      throw const FormatException('Unknown school export schema.');
    }
    for (final entry in tables.entries) {
      final fields = columns[entry.key]!;
      for (final row in entry.value) {
        final keys = row.keys.toSet();
        if (entry.key == 'subjects') keys.add('semesters');
        if (keys.length != fields.length ||
            !keys.containsAll(fields) ||
            row.values.any((v) => v != null && v is! String && v is! num)) {
          throw const FormatException('Unknown export column or type.');
        }
      }
    }
    final timestamp = exportedAt.toUtc().toIso8601String();
    final json = const JsonEncoder.withIndent('  ').convert({
      'format': format,
      'exportedAt': timestamp,
      'columns': columns,
      'tables': snapshot.canonicalTables,
    });
    final jsonBytes = utf8.encode(json);
    if (jsonBytes.length > maxJsonBytes) {
      throw const FormatException('Export exceeds supported size.');
    }
    final archive = Archive();
    archive.addFile(ArchiveFile.bytes('records.json', jsonBytes));
    final html = StringBuffer('''<!doctype html>
<html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>Skolary - Meine Schuldaten / My school records</title>
<style>body{font:16px system-ui,sans-serif;max-width:100rem;margin:auto;padding:1.5rem;color:#172033;background:#fff}h1,h2{line-height:1.2}section{overflow-x:auto;margin:2rem 0}table{border-collapse:collapse;width:100%}td,th{border:1px solid #ccd3de;padding:.45rem;vertical-align:top;text-align:left;white-space:pre-wrap;overflow-wrap:anywhere}th{background:#edf1f7}nav a{display:block;color:#1754a3}small{color:#495364}</style>
<h1>Meine Schuldaten / My school records</h1>
<p>Skolary by JStudios - offline export. Exportzeit / Exported: $timestamp</p>
<p>Persönliche, unverschlüsselte Daten. / Personal, unencrypted data. Keep this file private.</p>
<p>Noten in Zehnteln: 17 = 1.7. Uhrzeiten in Minuten ab Mitternacht: 480 = 08:00. Wochentage: 1 = Montag, 7 = Sonntag.</p>
<p>Grades in tenths; times in minutes after midnight; weekdays Monday=1 to Sunday=7. IDs link records across tables. Nested timetable and coverage data remain JSON.</p>
<nav>''');
    for (final table in columns.keys) {
      html.write(
        '<a href="#$table">${_html(_titles[table])} (${tables[table]!.length})</a>',
      );
    }
    html.write('</nav>');
    final names = {
      for (final row in tables['subjects']!) row['id']: row['name'],
    };
    for (final table in columns.keys) {
      final fields = columns[table]!;
      final rows = tables[table]!;
      final csv = StringBuffer('\uFEFF${fields.map(_cell).join(',')}\r\n');
      html.write(
        '<section id="$table"><h2>${_html(_titles[table])}</h2><small>$table - ${rows.length} rows</small><table><thead><tr>',
      );
      for (final col in fields) {
        html.write('<th>${_html(col)}</th>');
      }
      if (fields.contains('subject_id')) {
        html.write('<th>Fach / Subject</th>');
      }
      html.write('</tr></thead><tbody>');
      for (final row in rows) {
        csv.write('${fields.map((col) => _cell(row[col])).join(',')}\r\n');
        html.write('<tr>');
        for (final col in fields) {
          html.write('<td>${_html(row[col])}</td>');
        }
        if (fields.contains('subject_id')) {
          html.write('<td>${_html(names[row['subject_id']])}</td>');
        }
        html.write('</tr>');
      }
      html.write('</tbody></table></section>');
      archive.addFile(ArchiveFile.string('csv/$table.csv', csv.toString()));
    }
    archive.addFile(ArchiveFile.string('index.html', html.toString()));
    archive.addFile(
      ArchiveFile.string('open-encrypted-backup.html', offlineBackupReaderHtml),
    );
    archive.addFile(
      ArchiveFile.string(
        'README.txt',
        '''Skolary by JStudios - Portable school records
Format: $format
Exported (UTC): $timestamp

Extract the ZIP. Open index.html in any modern browser, without internet.
records.json contains the exact school-record tables, column names and types.
csv/ contains one UTF-8 BOM, comma-delimited CSV for each table, including empty tables.
Spreadsheet formula-like text is prefixed with an apostrophe in CSV only.
For lossless processing, use records.json. No Skolary installation or account required.

subject_id refers to subjects.id; template_id refers to school_schedule_templates.id.
grade_tenths / 10 gives the numeric grade; weight is the stored grade weight.
Minute fields count from local midnight; weekdays are Monday=1 through Sunday=7.
Semester labels and statuses are preserved as stored.
entries_json / before_json / after_json preserve timetable slot arrays.
covered_json preserves the recorded lesson-minute ranges of an absence.
HTML adds subject names for convenience; no calculated grades are substituted.

Includes the 14 synchronized school-record tables, not settings, profile images,
signatures, licenses, tokens or remote-only edits. This is NOT a restore file.
For Skolary restore, separately create a password-encrypted .skolarybackup.
Keep open-encrypted-backup.html separately: it can decrypt v1 backups locally
in a modern Web Crypto browser, even without Skolary or Microsoft login.
The ZIP contains unencrypted personal data. Store securely and share only intentionally.
''',
      ),
    );
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }
}
