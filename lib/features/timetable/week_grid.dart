import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shared/l10n/calendar_ui_strings.dart';

import '../../data/school_repository.dart';
import '../../shared/design/glass_panel.dart';
import 'lesson_blocks.dart';
import '../../shared/design/glass_theme.dart';
import '../attendance/absence_overlay.dart';

/// A shared gap only exists if all five school days have the SAME idle interval.
/// Different daily break times are rendered individually instead.
class JStudiosV071CommonBreak {
  const JStudiosV071CommonBreak(this.start, this.end);
  final int start;
  final int end;
  int get minutes => end - start;
}

class JStudiosV071WeekGeometry {
  const JStudiosV071WeekGeometry._();

  static List<JStudiosV071CommonBreak> dayBreaks(List<JStudiosV070Slot> slots) {
    if (slots.length < 2) {
      return const [];
    }
    final sorted = [...slots]
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    final gaps = <JStudiosV071CommonBreak>[];
    var latest = sorted.first.endMinute;
    for (final slot in sorted.skip(1)) {
      if (slot.startMinute > latest && slot.startMinute - latest >= 5) {
        gaps.add(JStudiosV071CommonBreak(latest, slot.startMinute));
      }
      latest = math.max(latest, slot.endMinute);
    }
    return gaps;
  }

  static List<JStudiosV071CommonBreak> commonBreaks(
    List<List<JStudiosV070Slot>> days,
  ) {
    if (days.length != 5 || days.any((day) => day.isEmpty)) {
      return const [];
    }
    // The old algorithm required every day's FIRST lesson to precede the
    // break. A free Monday morning therefore fragmented the pause, even when
    // all remaining school days shared the same bell-time interval.
    final dayGaps = [for (final day in days) dayBreaks(day)];
    final candidates = <JStudiosV071CommonBreak>[];
    for (final gaps in dayGaps) {
      for (final gap in gaps.where((g) => g.minutes >= 10)) {
        if (!candidates.any((g) => g.start == gap.start && g.end == gap.end)) {
          candidates.add(gap);
        }
      }
    }
    // Prefer the most specific common interval when some days have longer
    // free periods around it. Never paint a pause above an actual lesson.
    candidates.sort((a, b) => a.minutes.compareTo(b.minutes));
    final shared = <JStudiosV071CommonBreak>[];
    for (final gap in candidates) {
      final allUnoccupied = days.every(
        (day) => day.every(
          (slot) => slot.endMinute <= gap.start || slot.startMinute >= gap.end,
        ),
      );
      final attestations = dayGaps
          .where(
            (gaps) => gaps.any(
              (dayGap) => dayGap.start <= gap.start && dayGap.end >= gap.end,
            ),
          )
          .length;
      if (!allUnoccupied || attestations < 2) {
        continue;
      }
      if (shared.any(
        (existing) => existing.start < gap.end && gap.start < existing.end,
      )) {
        continue;
      }
      shared.add(gap);
    }
    shared.sort((a, b) => a.start.compareTo(b.start));
    return shared;
  }
}

/// Continuous timeline, with only COMMON breaks stretched to a readable
/// minimum. All five columns use precisely this same coordinate function.
class JStudiosV072TimeScale {
  const JStudiosV072TimeScale({
    required this.start,
    required this.end,
    required this.pixelsPerMinute,
    required this.breaks,
  });

  final int start;
  final int end;
  final double pixelsPerMinute;
  final List<JStudiosV071CommonBreak> breaks;

  double position(int minute) {
    var y = (minute - start) * pixelsPerMinute;
    for (final gap in breaks) {
      final duration = gap.minutes * pixelsPerMinute;
      final extra = math.max(0.0, 23.0 - duration);
      if (minute >= gap.end) {
        y += extra;
      } else if (minute > gap.start) {
        y += extra * (minute - gap.start) / gap.minutes;
      }
    }
    return y;
  }

  double get height => position(end) + 8;
}

/// Full-width five-day timetable. No horizontally scrolling minimum-width
/// canvas: every column is derived from the actual inner-screen constraints.
/// Keep this existing class name for the v0.7.1 regression tests.
class JStudiosV071WeekGrid extends StatelessWidget {
  const JStudiosV071WeekGrid({
    super.key,
    required this.days,
    required this.slots,
    required this.selectedDay,
    required this.subjectName,
    required this.subjectDetails,
    this.subjectShort,
    this.teacherShort,
    this.compactMode = false,
    this.scrollWithParent = false,
    required this.colorFor,
    this.absenceStatusFor,
    this.absenceSegmentsFor,
    this.assessmentFor,
    required this.onChooseDay,
    required this.onAdd,
    required this.onEdit,
    this.onEditBlock,
    required this.onTapLesson,
    required this.onQuickAbsence,
    required this.clock,
    required this.unassignedLabel,
    required this.breakLabel,
    required this.timeLabel,
    required this.editLabel,
    this.language = 'de',
  });

  final List<DateTime> days;
  final List<List<JStudiosV070Slot>> slots;
  final DateTime selectedDay;
  final String Function(int?) subjectName;
  final String Function(JStudiosV070Slot) subjectDetails;
  final String Function(int?)? subjectShort;
  final String Function(JStudiosV070Slot)? teacherShort;
  final bool compactMode;

  /// When true, the parent calendar owns all vertical scrolling.
  final bool scrollWithParent;
  final Color Function(JStudiosV070Slot) colorFor;
  final String? Function(DateTime, JStudiosV070Slot)? absenceStatusFor;
  final List<JStudiosV075AbsenceSegment> Function(DateTime, int, int)?
  absenceSegmentsFor;
  final JStudiosV074Assessment? Function(DateTime, JStudiosV070Slot)?
  assessmentFor;
  final ValueChanged<DateTime> onChooseDay;
  final ValueChanged<DateTime> onAdd;
  final void Function(DateTime, JStudiosV070Slot) onEdit;
  final void Function(DateTime, List<JStudiosV070Slot>)? onEditBlock;
  final void Function(DateTime, JStudiosV070Slot) onTapLesson;
  final void Function(DateTime, JStudiosV070Slot) onQuickAbsence;
  final String Function(int) clock;
  final String unassignedLabel;
  final String breakLabel;
  final String timeLabel;
  final String editLabel;
  final String language;
  CalendarUiStrings get _u => CalendarUiStrings(language);

  @override
  Widget build(BuildContext context) {
    final all = slots.expand((day) => day).toList();
    if (all.isEmpty || days.length != 5 || slots.length != 5) {
      return const SizedBox.shrink();
    }
    final first = all.map((e) => e.startMinute).reduce(math.min);
    final last = all.map((e) => e.endMinute).reduce(math.max);
    final common = JStudiosV071WeekGeometry.commonBreaks(slots);
    final ticks = all.map((slot) => slot.startMinute).toSet().toList()..sort();
    final colors = Theme.of(context).colorScheme;
    final oled = JStudiosV072Palette.oled(context);
    final glassTheme = JStudiosV073GlassTheme.of(context);

    return LayoutBuilder(
      builder: (context, limits) {
        const horizontalPadding = 12.0;
        final innerWidth = math.max(
          270.0,
          limits.maxWidth - horizontalPadding * 2,
        );
        final axisWidth = compactMode
            ? 41.0
            : innerWidth >= 850
            ? 96.0
            : innerWidth >= 700
            ? 82.0
            : 76.0;
        // Account for the outer border so the fifth day never gets clipped.
        final dayWidth = (innerWidth - 2 - axisWidth) / 5;
        final maxHeight = limits.maxHeight.isFinite ? limits.maxHeight : 730.0;
        const headerExtent = 53.0;
        // Fit as much of the full school day as readability permits. The old
        // 430dp floor + 1.44px/min ceiling forced avoidable scrolling even
        // on Fold inner screens with a short vertical viewport.
        final freeHeight = math.max(320.0, maxHeight - headerExtent - 18);
        final durationMinutes = math.max(1, last - first);
        final ppm = (freeHeight / durationMinutes)
            .clamp(compactMode ? 0.88 : 0.84, compactMode ? 1.20 : 1.28)
            .toDouble();
        final scale = JStudiosV072TimeScale(
          start: first,
          end: last,
          pixelsPerMinute: ppm,
          breaks: common,
        );
        final canvasHeight = scale.height;
        return SingleChildScrollView(
          key: const ValueKey('v071-week-vertical-scroll'),
          physics: scrollWithParent
              ? const NeverScrollableScrollPhysics()
              : null,
          primary: false,
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            8,
            horizontalPadding,
            scrollWithParent
                ? 16
                : compactMode
                ? 150
                : 48,
          ),
          child: SizedBox(
            width: innerWidth,
            child: Column(
              children: [
                SizedBox(
                  height: headerExtent,
                  child: Row(
                    children: [
                      SizedBox(
                        width: axisWidth,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 11),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              timeLabel,
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                        ),
                      ),
                      for (var i = 0; i < 5; i++)
                        SizedBox(
                          width: dayWidth,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: _dayHeader(context, days[i], dayWidth),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  key: const ValueKey('v072-week-canvas'),
                  width: innerWidth,
                  decoration: BoxDecoration(
                    color: oled ? glassTheme.low : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: oled
                          ? glassTheme.subtleOutline
                          : colors.outlineVariant,
                    ),
                  ),
                  child: SizedBox(
                    height: canvasHeight,
                    child: Stack(
                      children: [
                        for (var i = 0; i < 5; i++)
                          if (DateUtils.isSameDay(days[i], selectedDay))
                            Positioned(
                              left: axisWidth + dayWidth * i,
                              top: 0,
                              bottom: 0,
                              width: dayWidth,
                              child: IgnorePointer(
                                child: ColoredBox(
                                  color: colors.primary.withValues(
                                    alpha: 0.035,
                                  ),
                                ),
                              ),
                            ),
                        for (final tick in ticks)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: scale.position(tick),
                            child: IgnorePointer(
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: axisWidth,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        left: 11,
                                        top: 6,
                                      ),
                                      child: Text(
                                        clock(tick),
                                        maxLines: 1,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              fontSize: compactMode ? 9 : null,
                                            ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Divider(
                                      height: 1,
                                      color: colors.outlineVariant.withValues(
                                        alpha: 0.20,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        for (final gap in common)
                          Positioned(
                            left: axisWidth + 2,
                            right: 4,
                            top: scale.position(gap.start) + 1,
                            height: math.max(
                              17.0,
                              scale.position(gap.end) -
                                  scale.position(gap.start) -
                                  2,
                            ),
                            child: _pause(context, gap, true),
                          ),
                        for (var i = 0; i < 5; i++)
                          Positioned(
                            left: axisWidth + i * dayWidth,
                            width: dayWidth,
                            top: 0,
                            height: canvasHeight,
                            child: Stack(
                              children: [
                                for (final gap
                                    in JStudiosV071WeekGeometry.dayBreaks(
                                      slots[i],
                                    ))
                                  if (!common.any(
                                    (shared) =>
                                        shared.start < gap.end &&
                                        gap.start < shared.end,
                                  ))
                                    Positioned(
                                      left: 3,
                                      right: 3,
                                      top: scale.position(gap.start) + 1,
                                      height: math.max(
                                        8.0,
                                        scale.position(gap.end) -
                                            scale.position(gap.start) -
                                            2,
                                      ),
                                      child: _pause(context, gap, false),
                                    ),
                                for (final block
                                    in JStudiosV073LessonBlocks.collect(
                                      slots[i],
                                    ))
                                  Positioned(
                                    left: 3,
                                    right: 3,
                                    top: scale.position(block.startMinute) + 2,
                                    height: math.max(
                                      31.0,
                                      scale.position(block.endMinute) -
                                          scale.position(block.startMinute) -
                                          4,
                                    ),
                                    child: _lessonCard(
                                      context,
                                      days[i],
                                      block,
                                      dayWidth,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _pause(
    BuildContext context,
    JStudiosV071CommonBreak gap,
    bool common,
  ) {
    final colors = Theme.of(context).colorScheme;
    final oled = JStudiosV072Palette.oled(context);
    return Tooltip(
      message: '$breakLabel · ${_u.minutes(gap.minutes)}',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: oled
              ? JStudiosV073GlassTheme.of(context).high
              : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: colors.primary.withValues(alpha: 0.12)),
        ),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.local_cafe_outlined,
                size: common ? 13 : 11,
                color: colors.onSurfaceVariant,
              ),
              if (common) ...[
                const SizedBox(width: 5),
                Text(
                  '$breakLabel · ${_u.minutes(gap.minutes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontSize: 10.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayHeader(BuildContext context, DateTime day, double width) {
    final selected = DateUtils.isSameDay(day, selectedDay);
    final today = DateUtils.isSameDay(day, DateTime.now());
    final weekday = _u.weekdayShort(day);
    final shortLabel = '$weekday · ${day.day}';
    final fullLabel = '$weekday · ${_u.shortDate(day)}';
    return JStudiosV072GlassPanel(
      selected: selected,
      radius: 17,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('v071-day-${day.weekday}'),
          borderRadius: BorderRadius.circular(17),
          onTap: () => onChooseDay(day),
          child: SizedBox(
            height: 45,
            child: Row(
              children: [
                SizedBox(width: compactMode ? 1 : 5),
                if (today)
                  Container(
                    width: 4,
                    height: 20,
                    decoration: BoxDecoration(
                      color: JStudiosV073GlassTheme.of(context).accent,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                Expanded(
                  child: Text(
                    compactMode
                        ? '$weekday\n${day.day}'
                        : width < 132
                        ? shortLabel
                        : fullLabel,
                    maxLines: compactMode ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: compactMode ? 10.5 : null,
                    ),
                  ),
                ),
                if (!compactMode)
                  SizedBox(
                    width: 29,
                    height: 42,
                    child: IconButton(
                      onPressed: () => onAdd(day),
                      tooltip: editLabel,
                      padding: EdgeInsets.zero,
                      iconSize: 17,
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ),
                const SizedBox(width: 3),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _lessonCard(
    BuildContext context,
    DateTime day,
    JStudiosV073LessonBlock block,
    double width,
  ) {
    final slot = block.first;
    final colors = Theme.of(context).colorScheme;
    final accent = colorFor(slot);
    final subject = subjectName(slot.subjectId);
    final shortSubject = compactMode
        ? (subjectShort?.call(slot.subjectId) ?? subject)
        : subject;
    final shortTeacher = compactMode ? (teacherShort?.call(slot) ?? '') : '';
    final assigned = slot.subjectId != null;
    final details = subjectDetails(slot);
    final segments =
        absenceSegmentsFor?.call(day, block.startMinute, block.endMinute) ??
        const <JStudiosV075AbsenceSegment>[];
    final hasAbsence =
        segments.isNotEmpty ||
        block.slots.any((s) => absenceStatusFor?.call(day, s) != null);
    final assessments = <JStudiosV074Assessment>[];
    for (final s in block.slots) {
      final assessment = assessmentFor?.call(day, s);
      if (assessment != null) {
        assessments.add(assessment);
      }
    }
    final marked = assessments.isNotEmpty;
    final tooltip =
        '$subject · ${clock(block.startMinute)}–'
        '${clock(block.endMinute)}${details.isEmpty ? '' : ' · $details'}';
    final veryCompact = width < 126;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Color.alphaBlend(
          accent.withValues(alpha: assigned ? 0.16 : 0.055),
          JStudiosV072Palette.oled(context)
              ? JStudiosV073GlassTheme.of(context).low
              : colors.surfaceContainerLow,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(
            color: marked
                ? Color.lerp(accent, Colors.white, 0.36)!
                : accent.withValues(alpha: assigned ? 0.58 : 0.19),
            width: marked ? 3 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => block.isMultiple && onEditBlock != null
              ? onEditBlock!(day, block.slots)
              : onTapLesson(day, slot),
          onLongPress: assigned ? () => onQuickAbsence(day, slot) : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (segments.isNotEmpty)
                JStudiosV075AbsenceOverlay(
                  startMinute: block.startMinute,
                  endMinute: block.endMinute,
                  segments: segments,
                ),
              Row(
                children: [
                  Container(
                    width: 4,
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  SizedBox(width: veryCompact ? 4 : 7),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          assigned
                              ? shortSubject
                              : (compactMode ? '+' : unassignedLabel),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                fontSize: veryCompact ? 11 : 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (assigned && compactMode && shortTeacher.isNotEmpty)
                          Text(
                            shortTeacher,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        if (assigned && hasAbsence && !compactMode)
                          Text(
                            _u(CalendarUiMessage.absence),
                            maxLines: 1,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: colors.onSurface,
                                  fontSize: veryCompact ? 9 : 10,
                                ),
                          ),
                        if (assigned && marked && !compactMode)
                          Text(
                            assessments.first.kind == 'exam'
                                ? _u(CalendarUiMessage.exam)
                                : _u(CalendarUiMessage.test),
                            maxLines: 1,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(fontSize: veryCompact ? 9 : 10),
                          ),
                        if (assigned &&
                            !compactMode &&
                            !hasAbsence &&
                            !marked &&
                            (details.isNotEmpty || block.isMultiple))
                          Text(
                            block.isMultiple
                                ? '${_u.lessonCount(block.slots.length)}'
                                      '${veryCompact || details.isEmpty ? '' : ' · $details'}'
                                : details,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(fontSize: veryCompact ? 9.5 : 10.5),
                          ),
                      ],
                    ),
                  ),
                  if (!compactMode)
                    SizedBox(
                      width: veryCompact ? 28 : 34,
                      child: IconButton(
                        tooltip: editLabel,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 36,
                        ),
                        onPressed: () => block.isMultiple && onEditBlock != null
                            ? onEditBlock!(day, block.slots)
                            : onEdit(day, slot),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                      ),
                    ),
                ],
              ),
              if (assigned && marked && compactMode)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Tooltip(
                    message: assessments.first.kind == 'exam'
                        ? 'Klassenarbeit'
                        : 'Test',
                    child: Icon(
                      Icons.assignment_turned_in_rounded,
                      color: colors.onSurface,
                      size: 13,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
