import 'dart:convert';

import 'school_models.dart';

import 'dart:typed_data';

/// Deliberately separate from account backups and cloud snapshots. Only the
/// explicitly supported school-organization fields may cross accounts.
class SchoolSharePackage {
  static const format = 'skolary-school-share-v1';
  static const maxBytes = 2 * 1024 * 1024;
  final String _json;
  SchoolSharePackage._(this._json);

  Uint8List get bytes => Uint8List.fromList(utf8.encode(_json));
  Map<String, dynamic> get data => jsonDecode(_json) as Map<String, dynamic>;

  static Never _bad() =>
      throw const FormatException('Invalid school share file');
  static Map<String, dynamic> _object(Object? value, Set<String> fields) {
    if (value is! Map<String, dynamic> ||
        value.length != fields.length ||
        !value.keys.toSet().containsAll(fields)) {
      _bad();
    }
    return value;
  }

  static List<dynamic> _list(Object? v, int max) {
    if (v is! List || v.length > max) _bad();
    return v;
  }

  static String _text(Object? v, int max, {bool required = false}) {
    if (v is! String ||
        v.length > max ||
        (required && v.trim().isEmpty) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(v)) {
      _bad();
    }
    return v;
  }

  static int _int(Object? v, int min, int max) {
    if (v is! int || v < min || v > max) _bad();
    return v;
  }

  static SchoolSharePackage fromData(Map<String, Object?> value) =>
      decode(Uint8List.fromList(utf8.encode(jsonEncode(value))));

  static SchoolSharePackage decode(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) _bad();
    final root = _object(jsonDecode(utf8.decode(bytes)), {
      'format',
      'subjects',
      'week',
      'assessments',
      'includeSubjects',
    });
    if (root['format'] != format || root['includeSubjects'] is! bool) _bad();
    if (root['includeSubjects'] == false &&
        root['week'] == null &&
        root['assessments'] == null) {
      _bad();
    }
    final ids = <int>{};
    final names = <String>{};
    for (final item in _list(root['subjects'], 250)) {
      final s = _object(item, {
        if (item is Map && item.containsKey('semesters')) 'semesters',
        'id',
        'name',
        'category',
        'teacher',
        'room',
        'subjectShort',
        'teacherShort',
        'color',
      });
      JStudiosSubject.decodeTerms(s['semesters']);
      if (!ids.add(_int(s['id'], 1, 250)) ||
          !names.add(
            _text(s['name'], 80, required: true).trim().toLowerCase(),
          )) {
        _bad();
      }
      if (!const {
        'regular',
        'sport',
        'religion',
        'differentiation',
      }.contains(s['category'])) {
        _bad();
      }
      _text(s['teacher'], 80);
      _text(s['room'], 60);
      _text(s['subjectShort'], 12);
      _text(s['teacherShort'], 12);
      if (s['color'] != null) _int(s['color'], 0, 0xffffffff);
    }
    void subject(Object? v) {
      if (v is! int || !ids.contains(v)) _bad();
    }

    if (root['week'] != null) {
      final days = _list(root['week'], 7);
      if (days.length != 7) _bad();
      for (var i = 0; i < 7; i++) {
        final day = _object(days[i], {'weekday', 'slots'});
        if (day['weekday'] != i + 1) _bad();
        var end = 0;
        for (final item in _list(day['slots'], 100)) {
          final slot = _object(item, {
            'start',
            'end',
            'subject',
            'room',
            'teacher',
          });
          final a = _int(slot['start'], 0, 1439),
              b = _int(slot['end'], 1, 1440);
          if (a < end || b <= a) _bad();
          end = b;
          if (slot['subject'] != null) subject(slot['subject']);
          _text(slot['room'], 60);
          _text(slot['teacher'], 80);
        }
      }
    }
    if (root['assessments'] != null) {
      for (final item in _list(root['assessments'], 1000)) {
        final a = _object(item, {
          'day',
          'start',
          'end',
          'subject',
          'kind',
          'title',
          'semester',
        });
        final day = _text(a['day'], 10);
        final date = DateTime.tryParse(day);
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
            date == null ||
            date.toIso8601String().substring(0, 10) != day ||
            date.year < 2010 ||
            date.year > 2100) {
          _bad();
        }
        if (_int(a['end'], 1, 1440) <= _int(a['start'], 0, 1439)) _bad();
        subject(a['subject']);
        if (!const {'exam', 'test'}.contains(a['kind'])) _bad();
        _text(a['title'], 200, required: true);
        _text(a['semester'], 32, required: true);
      }
    }
    return SchoolSharePackage._(jsonEncode(root));
  }
}

class SchoolShareReview {
  const SchoolShareReview({
    required this.package,
    required this.accountScope,
    required this.fingerprint,
    required this.newSubjects,
    required this.existingSubjects,
    required this.newAssessments,
    required this.skippedAssessments,
    required this.newTimetable,
    required this.conflicts,
  });
  final SchoolSharePackage package;
  final String accountScope;
  final String fingerprint;
  final int newSubjects, existingSubjects, newAssessments, skippedAssessments;
  final bool newTimetable;
  final List<String> conflicts;
}
