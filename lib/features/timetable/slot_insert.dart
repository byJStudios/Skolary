import '../../data/school_repository.dart';
import '../../domain/timetable_core.dart';

/// Pure, testable insertion policy. The caller persists the resulting day in
/// one SQLite transaction via saveDay; no source data is modified on failure.
class JStudiosV074SlotInsert {
  const JStudiosV074SlotInsert._();
  static List<JStudiosV070Slot> insert({
    required List<JStudiosV070Slot> current,
    required int start,
    required int end,
    required int? subjectId,
    required String room,
    required String teacher,
    bool doubleLesson = false,
    String? replaceId,
  }) {
    if (start < 0 || end > 1440 || end <= start) {
      throw ArgumentError('Ungültige Unterrichtszeit.');
    }
    if (doubleLesson && (end - start < 2 || (end - start).isOdd)) {
      throw ArgumentError('Doppelstunde braucht zwei gleich lange Einheiten.');
    }
    for (final pause in JStudiosV065SchoolBell.breaks) {
      if (start < pause.endMinute && end > pause.startMinute) {
        throw ArgumentError(
          'Die bestehende Pause darf nicht überschrieben werden.',
        );
      }
    }
    final replaced = replaceId == null
        ? null
        : current.where((s) => s.id == replaceId).firstOrNull;
    final copy = current.where((s) => s.id != replaceId).toList();
    if (replaced != null && replaced.subjectId == null) {
      // The editing source may itself be a 90-minute empty placeholder.
      // Preserve the unused half even though replaceId is removed first.
      if (replaced.startMinute < start) {
        copy.add(
          JStudiosV070Slot(
            id: JStudiosV070Store.newId(),
            startMinute: replaced.startMinute,
            endMinute: start,
          ),
        );
      }
      if (replaced.endMinute > end) {
        copy.add(
          JStudiosV070Slot(
            id: JStudiosV070Store.newId(),
            startMinute: end,
            endMinute: replaced.endMinute,
          ),
        );
      }
    }
    final overlap = copy
        .where((s) => start < s.endMinute && end > s.startMinute)
        .toList();
    for (final slot in overlap) {
      if (slot.subjectId != null) {
        throw StateError(
          'Belegter Unterricht darf nicht überschrieben werden.',
        );
      }
      // Only empty placeholders may be split. Unoccupied remainder is kept
      // intact, including when a 90-minute "Fach zuweisen" slot becomes a
      // 45-minute single lesson. Existing assigned lessons are never touched.
    }
    copy.removeWhere(overlap.contains);
    for (final empty in overlap) {
      if (empty.startMinute < start) {
        copy.add(
          JStudiosV070Slot(
            id: JStudiosV070Store.newId(),
            startMinute: empty.startMinute,
            endMinute: start,
            subjectId: null,
            room: '',
            teacher: '',
          ),
        );
      }
      if (empty.endMinute > end) {
        copy.add(
          JStudiosV070Slot(
            id: JStudiosV070Store.newId(),
            startMinute: end,
            endMinute: empty.endMinute,
            subjectId: null,
            room: '',
            teacher: '',
          ),
        );
      }
    }
    final split = doubleLesson ? (end - start) ~/ 2 : end - start;
    var cursor = start;
    while (cursor < end) {
      copy.add(
        JStudiosV070Slot(
          id: JStudiosV070Store.newId(),
          startMinute: cursor,
          endMinute: cursor + split,
          subjectId: subjectId,
          room: room,
          teacher: teacher,
        ),
      );
      cursor += split;
    }
    JStudiosV070Store.validateSlots(copy);
    copy.sort((a, b) => a.startMinute.compareTo(b.startMinute));
    return copy;
  }
}
