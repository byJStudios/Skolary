import 'package:material_ui/material_ui.dart';

import '../../data/school_repository.dart';

/// A segment represents the exact *covered minutes*, not the whole lesson.
@immutable
class JStudiosV075AbsenceSegment {
  const JStudiosV075AbsenceSegment(this.from, this.to, this.status);
  final int from;
  final int to;
  final String status;
  int get duration => to - from;
}

class JStudiosV075AbsenceGeometry {
  const JStudiosV075AbsenceGeometry._();

  static int _priority(String? status) => switch (status) {
    'unexcused' => 3,
    'pending' => 2,
    'excused' => 1,
    _ => 0,
  };

  /// Merge multiple events, clipping to the displayed block. The highest
  /// status priority wins for overlapping minutes. Date-only comparisons
  /// prevent time zone/DST from incorrectly extending an absence.
  static List<JStudiosV075AbsenceSegment> calculate(
    DateTime day,
    int start,
    int end,
    List<JStudiosV070TimedAbsence> entries,
  ) {
    if (end <= start) {
      return const [];
    }
    final coverage = List<String?>.filled(end - start, null);
    for (final entry in entries) {
      if (entry.day.year != day.year ||
          entry.day.month != day.month ||
          entry.day.day != day.day) {
        continue;
      }
      for (final interval in entry.covered) {
        final from = interval.startMinute > start
            ? interval.startMinute
            : start;
        final to = interval.endMinute < end ? interval.endMinute : end;
        for (var minute = from; minute < to; minute++) {
          final i = minute - start;
          if (_priority(entry.status) > _priority(coverage[i])) {
            coverage[i] = entry.status;
          }
        }
      }
    }
    final segments = <JStudiosV075AbsenceSegment>[];
    String? status;
    var segmentStart = start;
    for (var i = 0; i <= coverage.length; i++) {
      final next = i == coverage.length ? null : coverage[i];
      if (next == status) {
        continue;
      }
      if (status != null) {
        segments.add(
          JStudiosV075AbsenceSegment(segmentStart, start + i, status),
        );
      }
      segmentStart = start + i;
      status = next;
    }
    return segments;
  }
}

/// Can sit behind timetable content without capturing any pointer gestures.
class JStudiosV075AbsenceOverlay extends StatelessWidget {
  const JStudiosV075AbsenceOverlay({
    super.key,
    required this.startMinute,
    required this.endMinute,
    required this.segments,
  });
  final int startMinute;
  final int endMinute;
  final List<JStudiosV075AbsenceSegment> segments;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final duration = endMinute - startMinute;
        if (duration <= 0 || !constraints.maxHeight.isFinite) {
          return const SizedBox.shrink();
        }
        return Stack(
          children: [
            for (final segment in segments)
              Positioned(
                left: 0,
                right: 0,
                top:
                    (segment.from - startMinute) /
                    duration *
                    constraints.maxHeight,
                height:
                    (segment.to - segment.from) /
                    duration *
                    constraints.maxHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.blueGrey.withValues(alpha: 0.49),
                    border: Border(
                      top: BorderSide(
                        color: Colors.blueGrey.shade200.withValues(alpha: 0.66),
                      ),
                      bottom: BorderSide(
                        color: Colors.blueGrey.shade200.withValues(alpha: 0.66),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
