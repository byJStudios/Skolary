import 'package:material_ui/material_ui.dart';

import '../../data/school_repository.dart';
import '../../shared/l10n/calendar_locale.dart';

/// Displays both the classic lesson-based records and the minute-accurate
/// entries in one date-grouped chronology. No data is migrated or rewritten.
class JStudiosV075AbsenceHistory extends StatefulWidget {
  const JStudiosV075AbsenceHistory({
    super.key,
    required this.timed,
    required this.legacy,
    required this.semester,
    required this.translate,
    required this.language,
    required this.onSelectTimed,
    this.onManageLegacy,
  });

  final List<JStudiosV070TimedAbsence> timed;
  final List<JStudiosAttendance> legacy;
  final String semester;
  final String Function(String) translate;
  final String language;
  final ValueChanged<JStudiosV070TimedAbsence> onSelectTimed;
  final VoidCallback? onManageLegacy;

  @override
  State<JStudiosV075AbsenceHistory> createState() =>
      _JStudiosV075AbsenceHistoryState();
}

/// No duplicate daily headers when one day has several excusal statuses.
class JStudiosV075HistoryDay {
  const JStudiosV075HistoryDay(this.day, this.timed, this.legacy);
  final DateTime day;
  final List<JStudiosV070TimedAbsence> timed;
  final List<JStudiosAttendance> legacy;

  int get minutes =>
      JStudiosV070Store.summarize(timed).totalMinutes +
      legacy.fold<int>(
        0,
        (sum, event) =>
            sum + (event.kind == 'absence' ? event.lessons * 45 : 0),
      );
}

class JStudiosV075HistoryGrouping {
  const JStudiosV075HistoryGrouping._();

  static List<JStudiosV075HistoryDay> group({
    required List<JStudiosV070TimedAbsence> timed,
    required List<JStudiosAttendance> legacy,
    bool newestFirst = true,
  }) {
    final items =
        <
          DateTime,
          ({
            List<JStudiosV070TimedAbsence> timed,
            List<JStudiosAttendance> legacy,
          })
        >{};
    DateTime dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);
    for (final entry in timed) {
      final day = dayOnly(entry.day);
      items
          .putIfAbsent(
            day,
            () => (
              timed: <JStudiosV070TimedAbsence>[],
              legacy: <JStudiosAttendance>[],
            ),
          )
          .timed
          .add(entry);
    }
    for (final entry in legacy) {
      final day = dayOnly(entry.day);
      items
          .putIfAbsent(
            day,
            () => (
              timed: <JStudiosV070TimedAbsence>[],
              legacy: <JStudiosAttendance>[],
            ),
          )
          .legacy
          .add(entry);
    }
    final dates = items.keys.toList()
      ..sort((a, b) => newestFirst ? b.compareTo(a) : a.compareTo(b));
    return [
      for (final date in dates)
        JStudiosV075HistoryDay(date, items[date]!.timed, items[date]!.legacy),
    ];
  }
}

class _JStudiosV075AbsenceHistoryState
    extends State<JStudiosV075AbsenceHistory> {
  bool _wholeYear = false;
  String _status = 'all';
  bool _newestFirst = true;
  late int _schoolYear;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _schoolYear = today.month >= 8 ? today.year : today.year - 1;
  }

  String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.'
      '${d.month.toString().padLeft(2, '0')}.${d.year}';
  String _clock(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:'
      '${(m % 60).toString().padLeft(2, '0')}';
  String _lessons(int m) => (m / 45).toStringAsFixed(2).replaceAll('.', ',');
  String _statusText(String value) => widget.translate(value);
  String _h(String key) => JStudiosV075RC2Locale.text(widget.language, key);

  bool _allowed(DateTime day, String semester, String status) {
    if (_status != 'all' && status != _status) {
      return false;
    }
    if (!_wholeYear) {
      return semester == widget.semester;
    }
    final from = DateTime(_schoolYear, 8, 1);
    final to = DateTime(_schoolYear + 1, 8, 1);
    return !day.isBefore(from) && day.isBefore(to);
  }

  Color _statusColor(BuildContext context, String status) => switch (status) {
    'excused' => const Color(0xFF65C99D),
    'pending' => const Color(0xFFFFC36B),
    'unexcused' => const Color(0xFFE97E83),
    _ => Theme.of(context).colorScheme.onSurfaceVariant,
  };

  @override
  Widget build(BuildContext context) {
    final timed = widget.timed
        .where((e) => _allowed(e.day, e.semester, e.status))
        .toList();
    final legacy = widget.legacy
        .where((e) => _allowed(e.day, e.semester, e.status))
        .toList();
    final days = JStudiosV075HistoryGrouping.group(
      timed: timed,
      legacy: legacy,
      newestFirst: _newestFirst,
    );
    final timedTotal = JStudiosV070Store.summarize(timed);
    final legacyMinutes = legacy.fold<int>(
      0,
      (n, e) => n + (e.kind == 'absence' ? e.lessons * 45 : 0),
    );
    final totalMinutes = timedTotal.totalMinutes + legacyMinutes;
    return ListView(
      key: const ValueKey('v075-rc2-absence-history'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 150),
      children: [
        Text(_h('history'), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(_h('semester'))),
            ButtonSegment(value: true, label: Text(_h('year'))),
          ],
          selected: {_wholeYear},
          onSelectionChanged: (v) => setState(() => _wholeYear = v.first),
        ),
        if (_wholeYear)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: _h('previousYear'),
                  onPressed: () => setState(() => _schoolYear--),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  '$_schoolYear/${_schoolYear + 1}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: _h('nextYear'),
                  onPressed: () => setState(() => _schoolYear++),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '${_h('semester')} ${widget.semester}',
              textAlign: TextAlign.center,
            ),
          ),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            for (final filter in ['all', 'pending', 'excused', 'unexcused'])
              FilterChip(
                key: ValueKey('v075-history-filter-$filter'),
                label: Text(filter == 'all' ? _h('all') : _statusText(filter)),
                selected: _status == filter,
                onSelected: (_) => setState(() => _status = filter),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                '${days.length} ${_h('days')} · $totalMinutes min · '
                '${_lessons(totalMinutes)} UStd.',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            TextButton.icon(
              onPressed: () => setState(() => _newestFirst = !_newestFirst),
              icon: Icon(
                _newestFirst
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded,
                size: 16,
              ),
              label: Text(_h(_newestFirst ? 'newest' : 'oldest')),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (widget.legacy.isNotEmpty && widget.onManageLegacy != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.history_rounded),
              onPressed: widget.onManageLegacy,
              label: Text(_h('manageOld')),
            ),
          ),
        if (days.isEmpty)
          Padding(padding: const EdgeInsets.all(20), child: Text(_h('empty'))),
        for (final day in days)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ExpansionTile(
                shape: const Border(),
                collapsedShape: const Border(),
                key: ValueKey('v075-history-day-${_date(day.day)}'),
                initiallyExpanded: days.length == 1,
                title: Text(
                  _date(day.day),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                subtitle: Text(
                  '${day.minutes} min · '
                  '${_lessons(day.minutes)} UStd. · '
                  '${JStudiosV075RC2Locale.entryCount(widget.language, day.timed.length + day.legacy.length)}',
                ),
                children: [
                  for (final event in day.timed)
                    ListTile(
                      leading: Icon(
                        Icons.circle,
                        size: 13,
                        color: _statusColor(context, event.status),
                      ),
                      title: Text(
                        '${_clock(event.fromMinute)}–'
                        '${_clock(event.toMinute)} · '
                        '${_statusText(event.status)}',
                      ),
                      subtitle: Text(
                        '${event.netMinutes} min · '
                        '${_lessons(event.netMinutes)} UStd.'
                        '${event.note.isEmpty ? '' : ' · ${event.note}'}',
                      ),
                      trailing: const Icon(Icons.edit_outlined, size: 19),
                      onTap: () => widget.onSelectTimed(event),
                    ),
                  for (final event in day.legacy)
                    ListTile(
                      leading: Icon(
                        Icons.circle,
                        size: 13,
                        color: _statusColor(context, event.status),
                      ),
                      title: Text(
                        '${event.lessons} UStd. · '
                        '${_statusText(event.status)}',
                      ),
                      subtitle: Text(
                        '${_h('oldNoTime')}'
                        '${event.note.isEmpty ? '' : ' · ${event.note}'}',
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
