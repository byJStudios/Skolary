import 'package:flutter/widgets.dart' show StringCharacters;

/// Optional short labels shared by the editor and phone timetable.
/// Missing labels are derived from full names, never persisted implicitly.
class JStudiosV075TimetableLabels {
  const JStudiosV075TimetableLabels._();

  static String subject(String fullName, String preferred) {
    final chosen = preferred.trim();
    if (chosen.isNotEmpty) {
      return chosen;
    }
    final words = fullName.trim().split(RegExp(r'\s+'));
    if (words.isEmpty || words.first.isEmpty) {
      return '?';
    }
    if (words.length > 1) {
      return words
          .where((word) => word.isNotEmpty)
          .take(5)
          .map((word) => word.characters.first.toUpperCase())
          .join();
    }
    final name = words.first;
    return name.characters.length <= 5
        ? name
        : name.characters.take(4).toString().toUpperCase();
  }

  static String teacher(String fullName, String preferred) {
    final chosen = preferred.trim();
    if (chosen.isNotEmpty) {
      return chosen;
    }
    final words = fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) {
      return '';
    }
    final surname = words.last;
    return (surname.characters.length <= 4
            ? surname
            : surname.characters.take(4).toString())
        .toUpperCase();
  }
}
