import '../../data/school_repository.dart';

/// Pure, reversible presentation grouping. The underlying slots are never
/// rewritten and attendance continues to use the original minute intervals.
class JStudiosV073LessonBlock {
  JStudiosV073LessonBlock(List<JStudiosV070Slot> slots)
    : slots = List.unmodifiable(slots);

  final List<JStudiosV070Slot> slots;
  JStudiosV070Slot get first => slots.first;
  JStudiosV070Slot get last => slots.last;
  bool get isMultiple => slots.length > 1;
  int get startMinute => first.startMinute;
  int get endMinute => last.endMinute;
  int get durationMinutes => endMinute - startMinute;
}

class JStudiosV073LessonBlocks {
  const JStudiosV073LessonBlocks._();

  static bool compatible(JStudiosV070Slot left, JStudiosV070Slot right) =>
      left.subjectId != null &&
      right.subjectId == left.subjectId &&
      left.endMinute == right.startMinute &&
      left.room.trim() == right.room.trim() &&
      left.teacher.trim() == right.teacher.trim();

  static List<JStudiosV073LessonBlock> collect(List<JStudiosV070Slot> source) {
    if (source.isEmpty) {
      return const [];
    }
    final ordered = [...source]
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    final result = <JStudiosV073LessonBlock>[];
    var current = <JStudiosV070Slot>[ordered.first];
    for (final next in ordered.skip(1)) {
      if (compatible(current.last, next)) {
        current.add(next);
      } else {
        result.add(JStudiosV073LessonBlock(current));
        current = [next];
      }
    }
    result.add(JStudiosV073LessonBlock(current));
    return result;
  }
}
