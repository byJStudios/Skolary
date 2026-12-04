import 'dart:convert';

import '../../domain/calendar_models.dart';
import '../../domain/timetable_provider.dart';
import '../../domain/timetable_source.dart';

/// The authorization adapter must verify the school, student and user
/// before supplying a complete, student-scoped day. No HTTP or credentials
/// are owned here. A school-wide response is not an acceptable substitute.
typedef UntisDayReader = Future<String> Function(DateTime day);

enum UntisPeriodStatus { regular, changed, additional, cancelled }

/// Display metadata stays separate from the effective attendance schedule.
/// A cancelled period is visible but never contributes teaching minutes.
class UntisPeriod {
  const UntisPeriod({
    required this.slot,
    required this.status,
    required this.subjectLabel,
    required this.previousTeachers,
    required this.previousRooms,
    required this.previousSubjects,
  });
  final JStudiosV070Slot slot;
  final UntisPeriodStatus status;
  final String subjectLabel, previousTeachers, previousRooms, previousSubjects;
  bool get cancelled => status == UntisPeriodStatus.cancelled;
  bool get changed =>
      status != UntisPeriodStatus.regular ||
      previousTeachers.isNotEmpty ||
      previousRooms.isNotEmpty ||
      previousSubjects.isNotEmpty;
  bool get countsAsInstruction => !cancelled;
}

class UntisDayDetails {
  UntisDayDetails(DateTime day, Iterable<UntisPeriod> periods)
    : day = DateTime(day.year, day.month, day.day),
      periods = List.unmodifiable(periods);
  final DateTime day;
  final List<UntisPeriod> periods;
  List<JStudiosV070Slot> get effectiveSlots => List.unmodifiable(
    periods.where((p) => p.countsAsInstruction).map((p) => p.slot),
  );
}

class UntisDayMapper {
  UntisDayMapper({
    required this.school,
    required this.student,
    required Map<int, int> subjectIds,
    required Set<int> localSubjects,
  }) : subjectIds = Map.unmodifiable(subjectIds),
       localSubjects = Set.unmodifiable(localSubjects) {
    if (school.trim().isEmpty ||
        student <= 0 ||
        this.subjectIds.entries.any(
          (e) => e.key <= 0 || !this.localSubjects.contains(e.value),
        )) {
      throw ArgumentError('Invalid Untis mapping.');
    }
  }

  final String school;
  final int student;
  final Map<int, int> subjectIds;
  final Set<int> localSubjects;

  static Map<String, dynamic> _object(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected Untis object.');
    }
    return value;
  }

  static List<dynamic> _list(Object? value) {
    if (value is! List) throw const FormatException('Expected Untis array.');
    return value;
  }

  static int _id(Object? value) {
    if (value is! int || value <= 0) {
      throw const FormatException('Invalid Untis ID.');
    }
    return value;
  }

  static String _label(Object? value) {
    if (value is! String || value.trim().isEmpty || value.length > 256) {
      throw const FormatException('Invalid Untis label.');
    }
    return value;
  }

  static Map<int, String> _names(Object? value) {
    final result = <int, String>{};
    for (final item in _list(value)) {
      final row = _object(item);
      final id = _id(row['id']);
      if (result.containsKey(id)) {
        throw const FormatException('Duplicate resource.');
      }
      result[id] = _label(row['displayName']);
    }
    return result;
  }

  static List<int> _active(Object? value) {
    final ids = <int>{};
    final result = <int>[];
    for (final item in _list(value)) {
      final row = _object(item);
      final id = _id(row['id']);
      if (!ids.add(id)) {
        throw const FormatException('Duplicate period resource.');
      }
      switch (row['status']) {
        case 'REGULAR':
        case 'ADDED':
          result.add(id);
        case 'REMOVED':
          break;
        default:
          throw const FormatException('Unknown resource status.');
      }
    }
    return result;
  }

  static List<int> _removed(Object? value) {
    // Validate the full resource list, not just the discarded entries.
    _active(value);
    return [
      for (final item in _list(value))
        if (_object(item)['status'] == 'REMOVED') _id(_object(item)['id']),
    ];
  }

  static int _minute(Object? value, DateTime day) {
    if (value is! String) throw const FormatException('Missing local time.');
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::00)?$')
        .firstMatch(value);
    if (match == null) {
      throw const FormatException('Expected minute-aligned civil time.');
    }
    final parts = [for (var i = 1; i <= 5; i++) int.parse(match.group(i)!)];
    if (parts[0] != day.year ||
        parts[1] != day.month ||
        parts[2] != day.day ||
        parts[3] > 23 ||
        parts[4] > 59) {
      throw const FormatException('Time outside requested day.');
    }
    return parts[3] * 60 + parts[4];
  }

  /// Conservative subset of the documented v3 payload. Unsupported status,
  /// ambiguous subject or unproven student membership blocks the whole day.
  /// Does not invent a local subject or conflate separate double periods.
  List<JStudiosV070Slot> map(String raw, DateTime day) =>
      mapDetails(raw, day).effectiveSlots;

  UntisDayDetails mapDetails(String raw, DateTime day) {
    if (day.isUtc || utf8.encode(raw).length > 2 * 1024 * 1024) {
      throw const FormatException('Invalid timetable window.');
    }
    final doc = _object(jsonDecode(raw));
    final header = _object(doc['headerData']);
    if (_object(header['school'])['tenantId'] != school) {
      throw const FormatException('Wrong Untis school.');
    }
    final master = _object(doc['masterData']);
    final subjects = _names(master['subjects']);
    final rooms = _names(master['rooms']);
    final teachers = _names(master['teachers']);
    final periods = _list(_object(doc['timetableData'])['periods']);
    if (periods.length > 128) {
      throw const FormatException('Too many periods for one day.');
    }
    final ids = <int>{};
    final details = <UntisPeriod>[];
    String labels(List<int> refs, Map<int, String> names) => refs
        .map(
          (id) =>
              names[id] ??
              (throw const FormatException('Unknown master resource.')),
        )
        .join(', ');
    for (final item in periods) {
      final period = _object(item);
      final id = _id(period['id']);
      if (!ids.add(id)) throw const FormatException('Duplicate period.');
      final start = _minute(period['start'], day);
      final end = _minute(period['end'], day);
      if (end <= start) throw const FormatException('Invalid period duration.');
      final status = switch (period['status']) {
        'REGULAR' => UntisPeriodStatus.regular,
        'CHANGED' => UntisPeriodStatus.changed,
        'ADDITIONAL' => UntisPeriodStatus.additional,
        'CANCELLED' => UntisPeriodStatus.cancelled,
        _ => throw const FormatException('Unsupported period status.'),
      };
      final cancelled = status == UntisPeriodStatus.cancelled;
      final students = _active(period['students']);
      if (!students.contains(student) &&
          !(cancelled && _removed(period['students']).contains(student))) {
        throw const FormatException('Student membership not verified.');
      }
      final activeSubjects = _active(period['subjects']);
      final removedSubjects = _removed(period['subjects']);
      final refs = cancelled && activeSubjects.isEmpty
          ? removedSubjects
          : activeSubjects;
      if (!cancelled &&
          (refs.length != 1 || !subjectIds.containsKey(refs.single))) {
        throw const FormatException('Subject mapping required.');
      }
      final subjectLabel = labels(refs, subjects);
      final activeTeachers = _active(period['teachers']);
      final activeRooms = _active(period['rooms']);
      final removedTeachers = _removed(period['teachers']);
      final removedRooms = _removed(period['rooms']);
      details.add(
        UntisPeriod(
          status: status,
          subjectLabel: subjectLabel,
          previousTeachers: labels(removedTeachers, teachers),
          previousRooms: labels(removedRooms, rooms),
          previousSubjects: labels(removedSubjects, subjects),
          slot: JStudiosV070Slot(
            id: 'untis:$id',
            startMinute: start,
            endMinute: end,
            subjectId: refs.length == 1 ? subjectIds[refs.single] : null,
            room: labels(activeRooms, rooms),
            teacher: labels(activeTeachers, teachers),
          ),
        ),
      );
    }
    details.sort((a, b) {
      final time = a.slot.startMinute.compareTo(b.slot.startMinute);
      return time == 0 ? a.slot.id.compareTo(b.slot.id) : time;
    });
    final result = UntisDayDetails(day, details);
    final slots = result.effectiveSlots;
    for (var i = 1; i < slots.length; i++) {
      if (slots[i].startMinute < slots[i - 1].endMinute) {
        throw const FormatException(
          'Overlapping student periods require review.',
        );
      }
    }
    return result;
  }
}

/// Composition seam for a verified future transport. No live endpoint,
/// account login or production registration is present.
class UntisTimetableProvider implements TimetableProvider {
  UntisTimetableProvider({
    required this.mapper,
    required this.readDay,
    required this.active,
  });
  final UntisDayMapper mapper;
  final UntisDayReader readDay;
  final bool Function() active;
  @override
  Future<List<JStudiosV070Slot>> slotsOn(DateTime date) async =>
      (await detailsOn(date)).effectiveSlots;

  Future<UntisDayDetails> detailsOn(DateTime date) async {
    if (date.isUtc) throw ArgumentError('School-local date required.');
    if (!active()) throw const TimetableUnavailable();
    final day = DateTime(date.year, date.month, date.day);
    final raw = await readDay(day);
    if (!active()) throw const TimetableUnavailable();
    return mapper.mapDetails(raw, day);
  }
}
