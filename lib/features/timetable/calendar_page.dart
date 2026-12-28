import '../../shared/widgets/subject_label.dart';
import '../../shared/widgets/floating_modal_sheet.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/workspace_edit_gate.dart';

import '../../core/app_settings.dart';
import '../../core/product_analytics.dart';
import '../../core/excuse_strings.dart';
import '../../shared/l10n/calendar_ui_strings.dart';
import '../../core/microsoft_auth.dart';
import '../../shared/layout/flex_layout.dart';
import '../../data/school_repository.dart';
import '../attendance/absence_history.dart';
import '../attendance/absences.dart';
import 'timetable_labels.dart';
import '../../shared/l10n/calendar_locale.dart';
import '../../domain/timetable_core.dart';
import '../../domain/timetable_provider.dart';
import '../../shared/layout/flex_mode.dart';
import 'week_grid.dart';
import 'calendar_compact_week_toolbar.dart';
import '../excuses/excuses.dart';
import '../../shared/design/glass_panel.dart';
import 'lesson_blocks.dart';
import 'slot_insert.dart';
import '../../shared/widgets/clock_input.dart';
import '../../shared/widgets/subject_picker.dart';
import '../attendance/absence_overlay.dart';

/// v0.7.0: per-account offline timetable and minute-accurate attendance.
/// No Graph requests; the existing v0.6.5 attendance history remains accessible.
class JStudiosV070Calendar extends StatefulWidget {
  const JStudiosV070Calendar({
    super.key,
    required this.user,
    required this.settings,
    this.repository,
    this.initialDate,
    this.weekSelection,
    this.initialView = 'calendar',
    this.initialRecordsFilter = 'all',
    this.onCreateExcuse,
    this.onProductMetric,
    this.initializeDefaultTemplateOnOpen = true,
  });
  final MicrosoftUser user;
  final AppSettingsController settings;

  /// Allows deterministic tests without platform path-provider state.
  final JStudiosSchoolRepository? repository;
  final DateTime? initialDate;

  /// A fresh browser replica must remain empty while awaiting its first
  /// cloud receive. Opening a calendar alone must not create local data.
  final bool initializeDefaultTemplateOnOpen;

  /// Dashboard shortcuts can open attendance directly; normal navigation
  /// keeps the timetable as its default.
  final String initialView;
  final String initialRecordsFilter;

  /// Opens the existing, account-scoped excuse module with a transient prefill.
  final ValueChanged<JStudiosV074ExcusePrefill>? onCreateExcuse;
  final ValueChanged<ProductMetric>? onProductMetric;

  /// Connected to the wide-screen app-bar glass controls; optional in tests.
  final ValueNotifier<DateTime>? weekSelection;

  @override
  State<JStudiosV070Calendar> createState() => _JStudiosV070CalendarState();
}

class _JStudiosV070CalendarState extends State<JStudiosV070Calendar> {
  JStudiosSchoolRepository? _repo;
  JStudiosV070Store? _store;
  bool _loading = true;
  String? _error;
  DateTime _selectedDay = DateTime.now();
  String _view = 'calendar';
  String _recordsFilter = 'all';
  bool _recordsNewestFirst = true;
  bool _showFullWeek = true;
  bool _viewInitialized = false;
  bool? _previousWide;
  int _refreshGeneration = 0;
  List<JStudiosSubject> _subjects = [];
  Map<int, JStudiosSubject> _subjectById = {};
  List<JStudiosV070Template> _templates = [];
  List<JStudiosV070TimedAbsence> _events = [];
  List<JStudiosV074Assessment> _assessments = [];
  Map<int, int> _colors = {};
  Map<int, ({String teacher, String room})> _subjectDefaults = {};
  Map<int, ({String subject, String teacher})> _subjectLabels = {};
  List<JStudiosV070TimedAbsence> _historyEvents = [];
  List<JStudiosAttendance> _legacyAttendance = [];
  Map<int, List<JStudiosV070Slot>> _week = {};

  String _t(String key) =>
      JStudiosV070Strings.text(widget.settings.effectiveLanguage, key);
  CalendarUiStrings get _u =>
      CalendarUiStrings(widget.settings.effectiveLanguage);
  DateTime _monday(DateTime d) =>
      DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));
  DateTime _dayAt(int offset) =>
      _monday(_selectedDay).add(Duration(days: offset));
  String _date(DateTime d) => _u.date(d);
  String _clock(int m) =>
      m == 1440 ? '24:00' : JStudiosV065TimeRange.asClock(m);
  String _minutes(int m) => _u.netMinutes(m);

  @override
  void initState() {
    super.initState();
    _selectedDay =
        widget.initialDate ?? widget.weekSelection?.value ?? DateTime.now();
    _view = const ['calendar', 'records', 'legacy'].contains(widget.initialView)
        ? widget.initialView
        : 'calendar';
    _recordsFilter =
        const [
          'all',
          'pending',
          'excused',
          'unexcused',
        ].contains(widget.initialRecordsFilter)
        ? widget.initialRecordsFilter
        : 'all';
    widget.weekSelection?.addListener(_onExternalDay);
    _recordView();
    unawaited(_open());
  }

  void _recordView() {
    widget.onProductMetric?.call(
      _view == 'calendar' ? ProductMetric.calendar : ProductMetric.absences,
    );
  }

  void _selectView(String value) {
    if (value == _view) return;
    setState(() => _view = value);
    _recordView();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wide = MediaQuery.sizeOf(context).width >= 700;
    if (!_viewInitialized || wide != _previousWide) {
      // Re-select a useful view when the foldable changes viewport class.
      _showFullWeek = wide;
      _previousWide = wide;
      _viewInitialized = true;
    }
  }

  void _onExternalDay() {
    final next = widget.weekSelection?.value;
    if (next == null || !mounted || DateUtils.isSameDay(next, _selectedDay)) {
      return;
    }
    setState(() => _selectedDay = next);
    unawaited(_refresh());
  }

  Future<void> _selectDay(DateTime next, {bool reload = false}) async {
    if (!mounted) {
      return;
    }
    setState(() => _selectedDay = next);
    final bridge = widget.weekSelection;
    if (bridge != null && !DateUtils.isSameDay(bridge.value, next)) {
      bridge.value = next;
    }
    if (reload) {
      await _refresh();
    }
  }

  Future<void> _moveSchoolDay(int shift) async {
    var day = _selectedDay;
    do {
      day = day.add(Duration(days: shift));
    } while (day.weekday > DateTime.friday);
    await _selectDay(day, reload: true);
  }

  Future<void> _open() async {
    JStudiosSchoolRepository? opened;
    try {
      opened =
          widget.repository ??
          await JStudiosSchoolRepository.open(
            tenantId: widget.user.tenantId,
            userId: widget.user.id,
          );
      if (!mounted) {
        if (widget.repository == null) {
          await opened.close();
        }
        return;
      }
      _repo = opened;
      _store = JStudiosV070Store(opened);
      if (widget.initializeDefaultTemplateOnOpen) {
        await _store!.ensureDefaultTemplate(defaultName: _t('myWeek'));
      }
      await _refresh();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      } else if (opened != null && widget.repository == null) {
        await opened.close();
      }
    }
  }

  Future<void> _refresh() async {
    final refreshNumber = ++_refreshGeneration;
    final store = _store;
    final repo = _repo;
    if (store == null || repo == null) {
      return;
    }
    try {
      final subjects = await repo.subjects();
      final templates = await store.templates();
      final colors = await store.subjectColors();
      final subjectDefaults = await store.subjectDefaults();
      final labels = await store.subjectLabels();
      final historyEvents = await store.timedAbsences();
      final legacyAttendance = await repo.attendance();
      final events = historyEvents
          .where((event) => event.semester == widget.settings.defaultSemester)
          .toList();
      final assessments = await store.assessments(
        semester: widget.settings.defaultSemester,
      );
      final TimetableProvider timetable = store;
      final week = <int, List<JStudiosV070Slot>>{};
      for (var i = 0; i < 7; i++) {
        week[i] = await timetable.slotsOn(_dayAt(i));
      }
      if (!mounted || refreshNumber != _refreshGeneration) {
        return;
      }
      setState(() {
        _subjects = subjects;
        _subjectById = {for (final subject in subjects) subject.id: subject};
        _templates = templates;
        _colors = colors;
        _subjectDefaults = subjectDefaults;
        _subjectLabels = labels;
        _historyEvents = historyEvents;
        _legacyAttendance = legacyAttendance;
        _events = events;
        _assessments = assessments;
        _week = week;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted && refreshNumber == _refreshGeneration) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant JStudiosV070Calendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.weekSelection != widget.weekSelection) {
      oldWidget.weekSelection?.removeListener(_onExternalDay);
      widget.weekSelection?.addListener(_onExternalDay);
      _onExternalDay();
    }
    if (oldWidget.settings.defaultSemester != widget.settings.defaultSemester) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    ++_refreshGeneration;
    widget.weekSelection?.removeListener(_onExternalDay);
    final repo = _repo;
    if (repo != null && widget.repository == null) {
      unawaited(repo.close());
    }
    super.dispose();
  }

  ({String teacher, String room}) _defaultsFor(int? subjectId) =>
      _subjectDefaults[subjectId] ?? (teacher: '', room: '');

  JStudiosSubject? _subject(int? id) => _subjectById[id];

  String _shortTeacher(JStudiosV070Slot slot) {
    final defaultTeacher = _defaultsFor(slot.subjectId).teacher.trim();
    final actualTeacher = slot.teacher.trim();
    // A one-off substitute teacher must not inherit the old teacher code.
    final preferred = actualTeacher == defaultTeacher
        ? _subjectLabels[slot.subjectId]?.teacher ?? ''
        : '';
    return JStudiosV075TimetableLabels.teacher(actualTeacher, preferred);
  }

  Color _color(JStudiosV070Slot slot) => Color(
    slot.subjectId == null
        ? 0xFF565D6B
        : (_colors[slot.subjectId] ?? 0xFF86A9EF),
  );

  /// Visual state only; never alters the persisted attendance source.
  List<JStudiosV075AbsenceSegment> _absenceSegmentsFor(
    DateTime date,
    int start,
    int end,
  ) => JStudiosV075AbsenceGeometry.calculate(date, start, end, _events);

  String? _absenceStatusFor(DateTime date, JStudiosV070Slot slot) {
    final events = _events.where(
      (event) =>
          DateUtils.isSameDay(event.day, date) &&
          event.covered.any((interval) => interval.overlap(slot.range) > 0),
    );
    if (events.any((event) => event.status == 'unexcused')) {
      return 'unexcused';
    }
    if (events.any((event) => event.status == 'pending')) {
      return 'pending';
    }
    return events.isNotEmpty ? 'excused' : null;
  }

  JStudiosV074Assessment? _assessmentFor(DateTime date, JStudiosV070Slot slot) {
    for (final item in _assessments) {
      if (item.matches(date, slot)) {
        return item;
      }
    }
    return null;
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _selectedDay,
      firstDate: DateTime(2010),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) {
      return;
    }
    await _selectDay(selected, reload: true);
  }

  Future<void> _moveWeek(int amount) async {
    await _selectDay(
      _selectedDay.add(Duration(days: 7 * amount)),
      reload: true,
    );
  }

  Future<void> _chooseTemplate() =>
      WorkspaceEditScope.run(context, () => _chooseTemplateImpl());

  Future<void> _chooseTemplateImpl() async {
    final store = _store;
    if (store == null) {
      return;
    }
    final selection = await showSkolaryFloatingSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_t('templates'), style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 14),
              for (final template in _templates)
                ListTile(
                  title: Text(template.name),
                  leading: Icon(
                    template.isActive
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                  ),
                  onTap: () => Navigator.pop(ctx, template.id),
                ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: Text(_t('duplicateTemplate')),
                onTap: () => Navigator.pop(ctx, '__new'),
              ),
            ],
          ),
        ),
      ),
    );
    if (selection == null || !mounted) {
      return;
    }
    try {
      if (selection == '__new') {
        final name = await _askTemplateName();
        if (name == null || name.trim().isEmpty) {
          return;
        }
        final current = _templates.where((t) => t.isActive).firstOrNull;
        final id = await store.createTemplate(name, copyFrom: current?.id);
        await store.activateTemplate(id);
      } else {
        await store.activateTemplate(selection);
      }
      await _refresh();
    } catch (e) {
      _showError(e);
    }
  }

  Future<String?> _askTemplateName() async {
    var templateName = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('duplicateTemplate')),
        content: TextField(
          autofocus: true,
          maxLength: 70,
          onChanged: (value) => templateName = value,
          decoration: InputDecoration(labelText: _t('templateName')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, templateName),
            child: Text(_t('save')),
          ),
        ],
      ),
    );
  }

  Future<int?> _pickClock(BuildContext ctx, int current) =>
      JStudiosV074ClockInput.show(
        ctx,
        current,
        language: widget.settings.effectiveLanguage,
      );

  Future<void> _editSlot(DateTime date, JStudiosV070Slot? original) =>
      WorkspaceEditScope.run(context, () => _editSlotImpl(date, original));

  Future<void> _editSlotImpl(DateTime date, JStudiosV070Slot? original) async {
    if (_store == null) {
      return;
    }
    var start = original?.startMinute ?? 7 * 60 + 50;
    var end = original?.endMinute ?? 8 * 60 + 35;
    int? subjectId = original?.subjectId;
    var onlyDate = true;
    final isEmptySlot = original == null || original.subjectId == null;
    var doubleLesson =
        isEmptySlot &&
        original != null &&
        original.endMinute - original.startMinute >= 90;
    var delete = false;
    var room = original?.room ?? _defaultsFor(subjectId).room;
    var teacher = original?.teacher ?? _defaultsFor(subjectId).teacher;
    try {
      final hadDateOverride = await _store!.hasDateOverride(date);
      if (!mounted) {
        return;
      }
      final monday = _monday(date);
      final weekStart = _date(monday);
      final accepted = await showSkolaryFloatingSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, update) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                8,
                20,
                MediaQuery.viewInsetsOf(ctx).bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      original == null ? _t('addLesson') : _t('editLesson'),
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 18),
                    OutlinedButton.icon(
                      key: const ValueKey('v075-rc3-slot-subject'),
                      icon: const Icon(Icons.menu_book_outlined),
                      label: SubjectLabel(
                        _subject(subjectId)?.name ?? _t('unassigned'),
                        _subjectLabels[subjectId]?.subject,
                      ),
                      onPressed: () async {
                        final chosen = await JStudiosV075SubjectPicker.show(
                          ctx,
                          subjects: _subjects
                              .where(
                                (s) =>
                                    s.availableIn(
                                      widget.settings.defaultSemester,
                                    ) ||
                                    s.id == subjectId,
                              )
                              .toList(),
                          labels: _subjectLabels,
                          language: widget.settings.effectiveLanguage,
                          colors: _colors,
                          selected: subjectId,
                          allowUnassigned: true,
                        );
                        if (chosen == null || !ctx.mounted) {
                          return;
                        }
                        update(() {
                          if (chosen.id != subjectId) {
                            subjectId = chosen.id;
                            final defaults = _defaultsFor(chosen.id);
                            room = defaults.room;
                            teacher = defaults.teacher;
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.schedule_rounded),
                            label: Text('${_t('from')} ${_clock(start)}'),
                            onPressed: () async {
                              final next = await _pickClock(ctx, start);
                              if (next != null && ctx.mounted) {
                                update(() => start = next);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.schedule_rounded),
                            label: Text('${_t('until')} ${_clock(end)}'),
                            onPressed: () async {
                              final next = await _pickClock(
                                ctx,
                                end == 1440 ? 1439 : end,
                              );
                              if (next != null && ctx.mounted) {
                                update(() => end = next);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    if (isEmptySlot) ...[
                      SwitchListTile.adaptive(
                        value: doubleLesson,
                        title: Text(_u(CalendarUiMessage.doubleLesson)),
                        subtitle: Text(_u(CalendarUiMessage.doubleHint)),
                        onChanged: (value) => update(() {
                          doubleLesson = value;
                          end = start + (value ? 90 : 45);
                        }),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      key: ValueKey('v075-slot-room-$subjectId'),
                      initialValue: room,
                      maxLength: 60,
                      onChanged: (value) => room = value,
                      decoration: InputDecoration(labelText: _t('room')),
                    ),
                    TextFormField(
                      key: ValueKey('v075-slot-teacher-$subjectId'),
                      initialValue: teacher,
                      maxLength: 80,
                      onChanged: (value) => teacher = value,
                      decoration: InputDecoration(labelText: _t('teacher')),
                    ),
                    SwitchListTile.adaptive(
                      value: onlyDate,
                      onChanged: (v) => update(() => onlyDate = v),
                      title: Text(
                        onlyDate
                            ? _t('onlyThisDay')
                            : _u.format(CalendarUiMessage.weeklyChange, {
                                'date': weekStart,
                              }),
                      ),
                      subtitle: Text(
                        onlyDate
                            ? _u.format(CalendarUiMessage.singleException, {
                                'date': _date(date),
                              })
                            : _u.format(CalendarUiMessage.weeklyInclusive, {
                                'date': weekStart,
                              }),
                      ),
                    ),
                    if (!onlyDate && hadDateOverride)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(_u(CalendarUiMessage.replaceException)),
                      ),
                    if (original != null)
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () {
                          delete = true;
                          Navigator.pop(ctx, true);
                        },
                        label: Text(_t('delete')),
                      ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      icon: const Icon(Icons.save_rounded),
                      label: Text(_t('save')),
                      onPressed: () => Navigator.pop(ctx, true),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      if (accepted != true || !mounted) {
        return;
      }
      final index = date.weekday - 1;
      final current = onlyDate
          ? [...?_week[index]]
          : await _store!.templateForDate(date);
      if (delete) {
        current.removeWhere(
          (s) =>
              s.id == original?.id ||
              original != null &&
                  !onlyDate &&
                  s.startMinute == original.startMinute,
        );
      } else {
        final replaceId =
            original != null && current.any((s) => s.id == original.id)
            ? original.id
            : current
                  .where((s) => s.startMinute == original?.startMinute)
                  .firstOrNull
                  ?.id;
        final updated = JStudiosV074SlotInsert.insert(
          current: current,
          start: start,
          end: end,
          subjectId: subjectId,
          room: room.trim(),
          teacher: teacher.trim(),
          doubleLesson: doubleLesson,
          replaceId: replaceId,
        );
        current
          ..clear()
          ..addAll(updated);
      }
      if (!widget.initializeDefaultTemplateOnOpen && _templates.isEmpty) {
        await _store!.ensureDefaultTemplate(defaultName: _t('myWeek'));
      }
      await _store!.saveDay(date, current, onlyThisDate: onlyDate);
      await _refresh();
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _editGroup(DateTime day, List<JStudiosV070Slot> slots) =>
      WorkspaceEditScope.run(context, () => _editGroupImpl(day, slots));

  Future<void> _editGroupImpl(
    DateTime day,
    List<JStudiosV070Slot> slots,
  ) async {
    if (slots.length < 2 || !mounted) {
      if (slots.isNotEmpty) {
        await _editSlot(day, slots.first);
      }
      return;
    }
    final emptyBlock = slots.every((slot) => slot.subjectId == null);
    final choice = await showSkolaryFloatingSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Row(
                  children: [
                    const Icon(Icons.view_agenda_outlined),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _u(CalendarUiMessage.lessonBlock),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(_u(CalendarUiMessage.blockActionHint)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: Text(_u(CalendarUiMessage.editBlock)),
                subtitle: Text(
                  '${_clock(slots.first.startMinute)}–'
                  '${_clock(slots.last.endMinute)}',
                ),
                onTap: () => Navigator.pop(ctx, -1),
              ),
              ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: Text(_u(CalendarUiMessage.blockAbsence)),
                onTap: () => Navigator.pop(ctx, -2),
              ),
              for (var i = 0; i < slots.length; i++)
                ListTile(
                  leading: const Icon(Icons.schedule_outlined),
                  title: Text(
                    emptyBlock
                        ? _u.format(CalendarUiMessage.assignIndividual, {
                            'count': i + 1,
                          })
                        : _u.format(CalendarUiMessage.individual, {
                            'count': i + 1,
                          }),
                  ),
                  subtitle: Text(
                    '${_clock(slots[i].startMinute)}–'
                    '${_clock(slots[i].endMinute)}',
                  ),
                  onTap: () => Navigator.pop(ctx, i),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) {
      return;
    }
    if (choice == -1) {
      await _editWholeBlock(day, slots);
    } else if (choice == -2) {
      await _absenceEditor(
        day,
        JStudiosV070Slot(
          id: slots.first.id,
          startMinute: slots.first.startMinute,
          endMinute: slots.last.endMinute,
          subjectId: slots.first.subjectId,
          room: slots.first.room,
          teacher: slots.first.teacher,
        ),
      );
    } else if (choice >= 0 && choice < slots.length) {
      await _editSlot(day, slots[choice]);
    }
  }

  Future<void> _editWholeBlock(DateTime day, List<JStudiosV070Slot> original) =>
      WorkspaceEditScope.run(context, () => _editWholeBlockImpl(day, original));

  Future<void> _editWholeBlockImpl(
    DateTime day,
    List<JStudiosV070Slot> original,
  ) async {
    if (_store == null || original.isEmpty) {
      return;
    }
    int? subjectId = original.first.subjectId;
    var teacher = original.first.teacher;
    var room = original.first.room;
    var onlyDate = true;
    final weekStart = _date(_monday(day));
    try {
      final accepted = await showSkolaryFloatingSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => StatefulBuilder(
          builder: (ctx, update) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                8,
                20,
                MediaQuery.viewInsetsOf(ctx).bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _u.format(CalendarUiMessage.editTogether, {
                        'count': original.length,
                      }),
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                    Text(
                      _u.format(CalendarUiMessage.preserveTimes, {
                        'from': _clock(original.first.startMinute),
                        'to': _clock(original.last.endMinute),
                      }),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      key: const ValueKey('v075-rc3-block-subject'),
                      icon: const Icon(Icons.menu_book_outlined),
                      label: SubjectLabel(
                        _subject(subjectId)?.name ?? _t('unassigned'),
                        _subjectLabels[subjectId]?.subject,
                      ),
                      onPressed: () async {
                        final chosen = await JStudiosV075SubjectPicker.show(
                          ctx,
                          subjects: _subjects
                              .where(
                                (s) =>
                                    s.availableIn(
                                      widget.settings.defaultSemester,
                                    ) ||
                                    s.id == subjectId,
                              )
                              .toList(),
                          labels: _subjectLabels,
                          language: widget.settings.effectiveLanguage,
                          colors: _colors,
                          selected: subjectId,
                          allowUnassigned: true,
                        );
                        if (chosen == null || !ctx.mounted) {
                          return;
                        }
                        update(() {
                          if (chosen.id != subjectId) {
                            subjectId = chosen.id;
                            final defaults = _defaultsFor(chosen.id);
                            teacher = defaults.teacher;
                            room = defaults.room;
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: ValueKey('v075-group-room-$subjectId'),
                      initialValue: room,
                      maxLength: 60,
                      onChanged: (v) => room = v,
                      decoration: InputDecoration(labelText: _t('room')),
                    ),
                    TextFormField(
                      key: ValueKey('v075-group-teacher-$subjectId'),
                      initialValue: teacher,
                      maxLength: 80,
                      onChanged: (v) => teacher = v,
                      decoration: InputDecoration(labelText: _t('teacher')),
                    ),
                    SwitchListTile.adaptive(
                      value: onlyDate,
                      onChanged: (v) => update(() => onlyDate = v),
                      title: Text(
                        onlyDate
                            ? _t('onlyThisDay')
                            : _u.format(CalendarUiMessage.weeklyChange, {
                                'date': weekStart,
                              }),
                      ),
                      subtitle: Text(
                        onlyDate
                            ? _u.format(CalendarUiMessage.onlyDate, {
                                'date': _date(day),
                              })
                            : _u.format(CalendarUiMessage.weeklyFrom, {
                                'date': weekStart,
                              }),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.save_rounded),
                      label: Text(_t('save')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      if (accepted != true || !mounted) {
        return;
      }
      final index = day.weekday - 1;
      final current = onlyDate
          ? [...?_week[index]]
          : await _store!.templateForDate(day);
      final ids = original.map((slot) => slot.id).toSet();
      final starts = original.map((slot) => slot.startMinute).toSet();
      current.removeWhere(
        (slot) =>
            ids.contains(slot.id) ||
            (!onlyDate && starts.contains(slot.startMinute)),
      );
      for (final slot in original) {
        current.add(
          slot.copyWith(
            subjectId: subjectId,
            clearSubject: subjectId == null,
            room: room.trim(),
            teacher: teacher.trim(),
          ),
        );
      }
      await _store!.saveDay(day, current, onlyThisDate: onlyDate);
      await _refresh();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _resetDay(DateTime date) =>
      WorkspaceEditScope.run(context, () => _resetDayImpl(date));

  Future<void> _resetDayImpl(DateTime date) async {
    try {
      await _store!.resetDayOverride(date);
      await _refresh();
    } catch (e) {
      _showError(e);
    }
  }

  Future<void> _quickAbsence(DateTime date, JStudiosV070Slot slot) =>
      WorkspaceEditScope.run(context, () => _quickAbsenceImpl(date, slot));

  Future<void> _quickAbsenceImpl(DateTime date, JStudiosV070Slot slot) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('fullLesson')),
        content: Text(
          '${_date(date)} · ${_clock(slot.startMinute)}–${_clock(slot.endMinute)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t('continue')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) {
      return;
    }
    await _absenceEditor(date, slot, initialMode: 'lesson');
  }

  Future<void> _absenceEditor(
    DateTime date,
    JStudiosV070Slot? slot, {
    String initialMode = 'time',
  }) => WorkspaceEditScope.run(
    context,
    () => _absenceEditorImpl(date, slot, initialMode: initialMode),
  );

  Future<void> _absenceEditorImpl(
    DateTime date,
    JStudiosV070Slot? slot, {
    String initialMode = 'time',
  }) async {
    if (_store == null) {
      return;
    }
    var mode = initialMode == 'lesson' && slot == null ? 'time' : initialMode;
    var start = slot?.startMinute ?? 7 * 60 + 50;
    var end = slot?.endMinute ?? 8 * 60 + 35;
    var status = 'pending';
    var kind = 'absence';
    var note = '';
    try {
      final TimetableProvider timetable = _store!;
      final slots = await timetable.slotsOn(date);
      if (!mounted) return;
      final lessonTimes = [
        for (final s in slots)
          if (s.isAssigned)
            JStudiosV065Lesson(
              number: s.startMinute,
              time: s.range,
              subjectId: s.subjectId.toString(),
              subjectName: _subject(s.subjectId)?.name ?? '',
            ),
      ]..sort((a, b) => a.time.startMinute.compareTo(b.time.startMinute));
      final all = lessonTimes.map((e) => e.time).toList();
      if (slot == null && all.isNotEmpty) {
        start = all.first.startMinute;
        end = all.last.endMinute;
      }
      final accepted = await showSkolaryFloatingSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, update) {
            final begin = mode == 'lesson' && slot != null
                ? slot.startMinute
                : mode == 'day' && all.isNotEmpty
                ? all.first.startMinute
                : start;
            final finish = mode == 'lesson' && slot != null
                ? slot.endMinute
                : mode == 'day' && all.isNotEmpty
                ? all.last.endMinute
                : end;
            final valid =
                begin < finish &&
                begin >= 0 &&
                finish <= 1440 &&
                (mode != 'day' || all.isNotEmpty);
            final result = valid
                ? JStudiosV065AttendanceMath.calculate([
                    JStudiosV065TimeRange(begin, finish),
                  ], lessonTimes)
                : null;
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  6,
                  20,
                  MediaQuery.viewInsetsOf(ctx).bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _t('recordAbsence'),
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${_date(date)} · ${mode == 'day'
                            ? _t('fullDay')
                            : mode == 'lesson'
                            ? _t('fullLesson')
                            : '${_clock(begin)}–${_clock(finish)}'}',
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (value, label) in [
                            ('time', _t('enterTime')),
                            ('lesson', _t('fullLesson')),
                            ('day', _t('fullDay')),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: mode == value,
                              onSelected: value == 'lesson' && slot == null
                                  ? null
                                  : (_) => update(() => mode = value),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (mode == 'time')
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () async {
                                  final next = await _pickClock(ctx, start);
                                  if (next != null && ctx.mounted) {
                                    update(() => start = next);
                                  }
                                },
                                child: Text('${_t('from')} ${_clock(start)}'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () async {
                                  final next = await _pickClock(
                                    ctx,
                                    end == 1440 ? 1439 : end,
                                  );
                                  if (next != null && ctx.mounted) {
                                    update(() => end = next);
                                  }
                                },
                                child: Text('${_t('until')} ${_clock(end)}'),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      if (result != null)
                        Card(
                          color: Theme.of(ctx).colorScheme.primaryContainer
                              .withValues(alpha: 0.55),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_t('netTime')}: ${_minutes(result.missedLessonMinutes)}',
                                  style: Theme.of(ctx).textTheme.titleMedium,
                                ),
                                if (result.outsideLessonMinutes > 0)
                                  Text(
                                    '${result.outsideLessonMinutes} ${_t('outsideTime')}',
                                  ),
                                if (result.missedLessonMinutes == 0)
                                  Text(
                                    _t('noLessonTime'),
                                    style: TextStyle(
                                      color: Theme.of(ctx).colorScheme.error,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: kind,
                        decoration: InputDecoration(labelText: _t('kind')),
                        items: [
                          DropdownMenuItem(
                            value: 'absence',
                            child: Text(_t('absence')),
                          ),
                          DropdownMenuItem(
                            value: 'late',
                            child: Text(_t('late')),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) update(() => kind = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: status,
                        decoration: InputDecoration(labelText: _t('status')),
                        items: [
                          DropdownMenuItem(
                            value: 'pending',
                            child: Text(_t('pending')),
                          ),
                          DropdownMenuItem(
                            value: 'excused',
                            child: Text(_t('excused')),
                          ),
                          DropdownMenuItem(
                            value: 'unexcused',
                            child: Text(_t('unexcused')),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) update(() => status = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: note,
                        maxLength: 500,
                        maxLines: 2,
                        onChanged: (value) => note = value,
                        decoration: InputDecoration(labelText: _t('note')),
                      ),
                      FilledButton.icon(
                        icon: const Icon(Icons.check_rounded),
                        onPressed:
                            result == null || result.missedLessonMinutes == 0
                            ? null
                            : () => Navigator.pop(ctx, true),
                        label: Text(_t('save')),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
      if (accepted != true || !mounted) {
        return;
      }
      if (mode == 'lesson' && slot != null) {
        start = slot.startMinute;
        end = slot.endMinute;
      } else if (mode == 'day' && all.isNotEmpty) {
        start = all.first.startMinute;
        end = all.last.endMinute;
      }
      await _store!.addTimedAbsence(
        day: date,
        fromMinute: start,
        toMinute: end,
        kind: kind,
        status: status,
        semester: widget.settings.defaultSemester,
        note: note,
      );
      await _refresh();
    } catch (e) {
      _showError(e);
    }
  }

  void _showError(Object error) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$error'), behavior: SnackBarBehavior.floating),
    );
  }

  Widget _slotCard(
    BuildContext context,
    DateTime day,
    JStudiosV070Slot slot, {
    bool dense = false,
  }) {
    final subject = _subject(slot.subjectId);
    final accent = _color(slot);
    final assigned = subject != null;
    final eventStatus = _absenceStatusFor(day, slot);
    final assessment = _assessmentFor(day, slot);
    if (!assigned) {
      // Only the vertically scrolling day list collapses empty periods.
      // The large five-day grid keeps a shared clock axis for every day.
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: SizedBox(
          height: 48,
          child: JStudiosV072GlassPanel(
            radius: 15,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('v072-empty-${slot.id}'),
                borderRadius: BorderRadius.circular(15),
                onTap: () => _editSlot(day, slot),
                child: Row(
                  children: [
                    Text(
                      '${_clock(slot.startMinute)}–${_clock(slot.endMinute)}',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _t('unassigned'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                    IconButton(
                      key: ValueKey('v070-edit-${slot.id}'),
                      tooltip: _t('editLesson'),
                      onPressed: () => _editSlot(day, slot),
                      icon: const Icon(Icons.edit_outlined, size: 19),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Color.alphaBlend(
          accent.withValues(alpha: 0.19),
          Theme.of(context).colorScheme.surfaceContainerLow,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(23),
          side: BorderSide(
            color: assessment == null
                ? accent.withValues(alpha: assigned ? .75 : .3)
                : Color.lerp(accent, Colors.white, 0.33)!,
            width: assessment == null ? 1 : 3,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(23),
          onTap: () =>
              assigned ? _absenceEditor(day, slot) : _editSlot(day, slot),
          onLongPress: assigned ? () => _quickAbsence(day, slot) : null,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            child: Stack(
              children: [
                Positioned.fill(
                  child: JStudiosV075AbsenceOverlay(
                    startMinute: slot.startMinute,
                    endMinute: slot.endMinute,
                    segments: _absenceSegmentsFor(
                      day,
                      slot.startMinute,
                      slot.endMinute,
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(dense ? 10 : 14),
                  child: Row(
                    children: [
                      Container(
                        width: 4,
                        height: dense ? 38 : 45,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SubjectLabel(
                              subject.name,
                              _subjectLabels[subject.id]?.subject,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${_clock(slot.startMinute)}–${_clock(slot.endMinute)}'
                              '${slot.room.isEmpty ? '' : ' · ${slot.room}'}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (assessment != null)
                        Tooltip(
                          message: assessment.title,
                          child: const Padding(
                            padding: EdgeInsets.only(right: 7),
                            child: Icon(
                              Icons.assignment_turned_in_outlined,
                              size: 19,
                            ),
                          ),
                        ),
                      if (eventStatus != null)
                        Tooltip(
                          message: '${_t('absence')} · ${_t(eventStatus)}',
                          child: Padding(
                            padding: const EdgeInsets.only(right: 2),
                            child: Icon(
                              Icons.event_busy_rounded,
                              size: 19,
                              color: eventStatus == 'unexcused'
                                  ? Theme.of(context).colorScheme.error
                                  : eventStatus == 'pending'
                                  ? const Color(0xFFD99D38)
                                  : const Color(0xFF57B79F),
                            ),
                          ),
                        ),
                      IconButton(
                        key: ValueKey('v070-edit-${slot.id}'),
                        tooltip: _t('editLesson'),
                        onPressed: () => _editSlot(day, slot),
                        icon: const Icon(Icons.edit_outlined, size: 19),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _groupDayCard(
    BuildContext context,
    DateTime date,
    JStudiosV073LessonBlock block, {
    bool dense = false,
  }) {
    final slot = block.first;
    final accent = _color(slot);
    final subject = _subject(slot.subjectId);
    final details = [
      slot.teacher,
      slot.room,
    ].where((value) => value.trim().isNotEmpty).join(' · ');
    final anyAbsence = block.slots.any(
      (s) => _absenceStatusFor(date, s) != null,
    );
    final anyAssessment = block.slots.any(
      (s) => _assessmentFor(date, s) != null,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        color: Color.alphaBlend(
          accent.withValues(alpha: 0.16),
          Theme.of(context).colorScheme.surfaceContainerLow,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: anyAssessment
                ? Color.lerp(accent, Colors.white, 0.33)!
                : accent.withValues(alpha: 0.72),
            width: anyAssessment ? 3 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _editGroup(date, block.slots),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                Positioned.fill(
                  child: JStudiosV075AbsenceOverlay(
                    startMinute: block.startMinute,
                    endMinute: block.endMinute,
                    segments: _absenceSegmentsFor(
                      date,
                      block.startMinute,
                      block.endMinute,
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(dense ? 10 : 14),
                  child: Row(
                    children: [
                      Container(
                        width: 4,
                        height: dense ? 46 : 55,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SubjectLabel(
                              subject?.name ?? _t('unassigned'),
                              _subjectLabels[subject?.id]?.subject,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              '${_clock(block.startMinute)}–${_clock(block.endMinute)}'
                              ' · ${_u.lessonCount(block.slots.length)} · ${_u.minutes(block.durationMinutes)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (details.isNotEmpty)
                              Text(
                                details,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                          ],
                        ),
                      ),
                      if (anyAssessment)
                        Tooltip(
                          message: _u(CalendarUiMessage.assessment),
                          child: Icon(
                            Icons.assignment_turned_in_outlined,
                            size: 18,
                          ),
                        ),
                      if (anyAbsence)
                        Tooltip(
                          message: _u(CalendarUiMessage.absence),
                          child: Icon(Icons.event_busy_rounded, size: 18),
                        ),
                      IconButton(
                        tooltip: _u(CalendarUiMessage.editBlockShort),
                        onPressed: () => _editGroup(date, block.slots),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dayColumn(BuildContext context, DateTime date, {bool dense = false}) {
    final slots = (_week[date.weekday - 1] ?? []).toList()
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    final names = [
      _t('monday'),
      _t('tuesday'),
      _t('wednesday'),
      _t('thursday'),
      _t('friday'),
      _t('saturday'),
      _t('sunday'),
    ];
    final children = <Widget>[
      Text(
        '${names[date.weekday - 1]} · ${_u.shortDate(date)}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 6),
    ];
    var lastEnd = -1;
    for (final block in JStudiosV073LessonBlocks.collect(slots)) {
      final slot = block.first;
      final gap = lastEnd < 0 ? 0 : block.startMinute - lastEnd;
      if (gap >= 5) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: JStudiosV072GlassPanel(
              radius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Row(
                children: [
                  const Icon(Icons.coffee_outlined, size: 15),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '${_t('break').split(' · ').first} · ${_u.minutes(gap)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      children.add(
        block.isMultiple
            ? _groupDayCard(context, date, block, dense: dense)
            : _slotCard(context, date, slot, dense: dense),
      );
      lastEnd = block.endMinute;
    }
    if (slots.isEmpty) {
      children.add(Text(_t('noLessons')));
    }
    children.add(const SizedBox(height: 8));
    children.add(
      OutlinedButton.icon(
        icon: const Icon(Icons.add_rounded),
        label: Text(_t('addLesson')),
        onPressed: () => _editSlot(date, null),
      ),
    );
    children.add(
      TextButton.icon(
        icon: const Icon(Icons.restore_rounded),
        label: Text(_t('resetOverride')),
        onPressed: () => _resetDay(date),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Future<void> _compactLessonDetails(
    DateTime date,
    List<JStudiosV070Slot> slots,
  ) => WorkspaceEditScope.run(
    context,
    () => _compactLessonDetailsImpl(date, slots),
  );

  Future<void> _compactLessonDetailsImpl(
    DateTime date,
    List<JStudiosV070Slot> slots,
  ) async {
    if (slots.isEmpty || !mounted) {
      return;
    }
    final first = slots.first;
    final subject = _subject(first.subjectId);
    final start = slots.first.startMinute;
    final end = slots.last.endMinute;
    final action = await showSkolaryFloatingSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                subject?.name ?? _t('unassigned'),
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text('${_date(date)} · ${_clock(start)}–${_clock(end)}'),
              if (first.teacher.isNotEmpty)
                Text('${_t('teacher')}: ${first.teacher}'),
              if (first.room.isNotEmpty) Text('${_t('room')}: ${first.room}'),
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(_u(CalendarUiMessage.editTeaching)),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
              ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: Text(_t('recordAbsence')),
                onTap: () => Navigator.pop(ctx, 'absence'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (action == 'edit') {
      if (slots.length > 1) {
        await _editGroup(date, slots);
      } else {
        await _editSlot(date, first);
      }
    } else if (action == 'absence') {
      await _absenceEditor(
        date,
        JStudiosV070Slot(
          id: first.id,
          startMinute: start,
          endMinute: end,
          subjectId: first.subjectId,
          teacher: first.teacher,
          room: first.room,
        ),
      );
    }
  }

  Widget _compactWeekToolbar() {
    final monday = _monday(_selectedDay);
    final friday = monday.add(const Duration(days: 4));
    return CalendarCompactWeekToolbar(
      weekLabel: '${_date(monday)} – ${_date(friday)}',
      translate: _t,
      onPreviousWeek: () => unawaited(_moveWeek(-1)),
      onNextWeek: () => unawaited(_moveWeek(1)),
      onChooseDate: () => unawaited(_pickDate()),
      onToday: () => unawaited(_selectDay(DateTime.now(), reload: true)),
      onDayView: () => setState(() => _showFullWeek = false),
      onTemplates: () => unawaited(_chooseTemplate()),
      onRecordAbsence: () => unawaited(_absenceEditor(_selectedDay, null)),
    );
  }

  Widget _weekGrid(
    BuildContext context,
    BoxConstraints constraints, {
    bool followParentScroll = false,
  }) {
    return JStudiosV071WeekGrid(
      key: const ValueKey('v071-week-grid'),
      days: [for (var i = 0; i < 5; i++) _dayAt(i)],
      slots: [for (var i = 0; i < 5; i++) _week[i] ?? const []],
      selectedDay: _selectedDay,
      compactMode: constraints.maxWidth < 700,
      scrollWithParent: followParentScroll,
      subjectShort: (id) => _subjectLabels[id]?.subject ?? '',
      teacherShort: _shortTeacher,
      subjectName: (id) => _subject(id)?.name ?? _t('unassigned'),
      subjectDetails: (slot) => [
        slot.teacher,
        slot.room,
      ].where((value) => value.isNotEmpty).join(' · '),
      colorFor: _color,
      absenceStatusFor: _absenceStatusFor,
      absenceSegmentsFor: _absenceSegmentsFor,
      assessmentFor: _assessmentFor,
      onChooseDay: (day) {
        unawaited(_selectDay(day));
        if (constraints.maxWidth < 700) {
          setState(() => _showFullWeek = false);
        }
      },
      onAdd: (day) => _editSlot(day, null),
      onEdit: _editSlot,
      onEditBlock: (day, slots) {
        if (constraints.maxWidth < 700) {
          unawaited(_compactLessonDetails(day, slots));
        } else {
          unawaited(_editGroup(day, slots));
        }
      },
      onTapLesson: (day, slot) {
        if (slot.subjectId == null) {
          unawaited(_editSlot(day, slot));
        } else if (constraints.maxWidth < 700) {
          unawaited(_compactLessonDetails(day, [slot]));
        } else {
          unawaited(_absenceEditor(day, slot));
        }
      },
      onQuickAbsence: _quickAbsence,
      clock: _clock,
      unassignedLabel: _t('unassigned'),
      breakLabel: _t('break').split(' · ').first,
      timeLabel: _t('time'),
      editLabel: _t('editLesson'),
      language: widget.settings.effectiveLanguage,
    );
  }

  Widget _calendarBody(
    BuildContext context, {
    bool dense = false,
    bool forceDay = false,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final weekView =
            !forceDay && _showFullWeek && constraints.maxWidth >= 320;
        if (weekView && constraints.maxWidth < 700) {
          // Both controls and grid are ONE scrollable body. The timetable's
          // own weekday header replaces the former duplicate day strip.
          return ListView(
            key: const ValueKey('v075-rc3-compact-calendar-scroll'),
            padding: const EdgeInsets.only(bottom: 150),
            children: [
              _compactWeekToolbar(),
              _weekGrid(context, constraints, followParentScroll: true),
            ],
          );
        }
        if (weekView) {
          return Column(
            children: [
              _calendarHeader(context),
              Expanded(child: _weekGrid(context, constraints)),
            ],
          );
        }
        return ListView(
          key: const ValueKey('v070-calendar-day'),
          // Book/Tabletop already have a separated navigation pane. Do not
          // waste 150dp below the actual day timetable in these postures.
          padding: EdgeInsets.fromLTRB(12, 6, 12, forceDay ? 18 : 150),
          children: [
            if (!forceDay) _calendarHeader(context),
            if (_showFullWeek && !forceDay)
              for (var i = 0; i < 5; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: _dayColumn(context, _dayAt(i), dense: dense),
                )
            else
              _dayColumn(context, _selectedDay, dense: dense),
          ],
        );
      },
    );
  }

  Widget _glassOption(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback action, {
    bool selected = false,
  }) {
    return JStudiosV072GlassPanel(
      radius: 15,
      selected: selected,
      blur: true,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: action,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: 7),
                Text(
                  label,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dayStrip(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      key: const ValueKey('v072-cover-day-strip'),
      children: [
        for (var i = 0; i < 5; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 5),
              child: JStudiosV072GlassPanel(
                radius: 14,
                padding: EdgeInsets.zero,
                selected: DateUtils.isSameDay(_dayAt(i), _selectedDay),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('v072-cover-day-$i'),
                    onTap: () => unawaited(_selectDay(_dayAt(i))),
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 48,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _u.weekdayShort(_dayAt(i)),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color:
                                      DateUtils.isSameDay(
                                        _dayAt(i),
                                        DateTime.now(),
                                      )
                                      ? colors.primary
                                      : colors.onSurface,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          Text(
                            '${_dayAt(i).day}',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _calendarHeader(BuildContext context) {
    final monday = _monday(_selectedDay);
    return LayoutBuilder(
      builder: (context, limits) {
        final compact = limits.maxWidth < 600;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 14 : 16,
            6,
            compact ? 14 : 16,
            6,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _t('timetable'),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        Text(
                          '${_date(monday)} – '
                          '${_date(monday.add(const Duration(days: 4)))}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (!compact && widget.weekSelection == null)
                    JStudiosV072WeekNavigation(
                      language: widget.settings.effectiveLanguage,
                      day: _selectedDay,
                      onPrevious: () => unawaited(_moveWeek(-1)),
                      onNext: () => unawaited(_moveWeek(1)),
                      onPickDate: () => unawaited(_pickDate()),
                      previousLabel: _t('previousWeek'),
                      nextLabel: _t('nextWeek'),
                      dateLabel: _t('chooseDate'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (compact) ...[
                Row(
                  children: [
                    JStudiosV072GlassAction(
                      key: const ValueKey('v072-cover-previous'),
                      icon: Icons.chevron_left_rounded,
                      tooltip: _t('previousWeek'),
                      onPressed: () => unawaited(
                        _showFullWeek ? _moveWeek(-1) : _moveSchoolDay(-1),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          '${[_t('monday'), _t('tuesday'), _t('wednesday'), _t('thursday'), _t('friday'), _t('saturday'), _t('sunday')][_selectedDay.weekday - 1]} · ${_date(_selectedDay)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    JStudiosV072GlassAction(
                      key: const ValueKey('v072-cover-next'),
                      icon: Icons.chevron_right_rounded,
                      tooltip: _t('nextWeek'),
                      onPressed: () => unawaited(
                        _showFullWeek ? _moveWeek(1) : _moveSchoolDay(1),
                      ),
                    ),
                    const SizedBox(width: 5),
                    JStudiosV072GlassAction(
                      icon: Icons.calendar_month_outlined,
                      tooltip: _t('chooseDate'),
                      onPressed: () => unawaited(_pickDate()),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _dayStrip(context),
                const SizedBox(height: 11),
              ],
              if (compact)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            unawaited(_selectDay(DateTime.now(), reload: true)),
                        icon: const Icon(Icons.today_outlined, size: 18),
                        label: Text(
                          _t('today'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            setState(() => _showFullWeek = !_showFullWeek),
                        icon: Icon(
                          _showFullWeek
                              ? Icons.view_day_outlined
                              : Icons.view_week_outlined,
                          size: 18,
                        ),
                        label: Text(
                          _showFullWeek
                              ? _t('shortDayView')
                              : _t('shortWeekView'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: _u(CalendarUiMessage.moreActions),
                      icon: const Icon(Icons.more_horiz_rounded),
                      onSelected: (action) {
                        if (action == 'templates') {
                          unawaited(_chooseTemplate());
                        } else if (action == 'absence') {
                          unawaited(_absenceEditor(_selectedDay, null));
                        }
                      },
                      itemBuilder: (ctx) => [
                        PopupMenuItem(
                          value: 'templates',
                          child: Text(_t('templates')),
                        ),
                        PopupMenuItem(
                          value: 'absence',
                          child: Text(_t('recordAbsence')),
                        ),
                      ],
                    ),
                  ],
                )
              else
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    _glassOption(
                      context,
                      Icons.today_outlined,
                      _t('today'),
                      () => unawaited(_selectDay(DateTime.now(), reload: true)),
                    ),
                    _glassOption(
                      context,
                      Icons.collections_bookmark_outlined,
                      _templates.where((e) => e.isActive).firstOrNull?.name ??
                          _t('templates'),
                      () => unawaited(_chooseTemplate()),
                    ),
                    _glassOption(
                      context,
                      _showFullWeek
                          ? Icons.view_day_outlined
                          : Icons.view_week_outlined,
                      _showFullWeek ? _t('dayView') : _t('weekView'),
                      () => setState(() => _showFullWeek = !_showFullWeek),
                    ),
                    _glassOption(
                      context,
                      Icons.person_off_outlined,
                      _t('recordAbsence'),
                      () => unawaited(_absenceEditor(_selectedDay, null)),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  /// A pending minute record can launch the EXISTING excuse editor with
  /// its date, net time and note already filled. Opening the share sheet
  /// deliberately never modifies the absence status.
  Future<void> _openRecordActions(JStudiosV070TimedAbsence item) =>
      WorkspaceEditScope.run(context, () => _openRecordActionsImpl(item));

  Future<void> _openRecordActionsImpl(JStudiosV070TimedAbsence item) async {
    if (item.status == 'excused') {
      await _changeStatus(item);
      return;
    }
    final action = await showSkolaryFloatingSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(_u(CalendarUiMessage.pendingExcuse)),
              subtitle: Text(
                '${_date(item.day)} · ${_clock(item.fromMinute)}–'
                '${_clock(item.toMinute)} · ${_u.minutes(item.netMinutes)}',
              ),
            ),
            ListTile(
              key: const ValueKey('v075-rc5-create-excuse'),
              leading: const Icon(Icons.description_outlined),
              title: Text(
                ExcuseStrings(widget.settings.effectiveLanguage)(
                  ExcuseMessage.title,
                ),
              ),
              onTap: () => Navigator.pop(ctx, 'create'),
            ),
            ListTile(
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: Text(_u(CalendarUiMessage.editStatus)),
              onTap: () => Navigator.pop(ctx, 'status'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) {
      return;
    }
    if (action == 'status') {
      await _changeStatus(item);
    } else if (action == 'create') {
      final handoff = widget.onCreateExcuse;
      if (handoff == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_u(CalendarUiMessage.excuseUnavailable))),
        );
        return;
      }
      handoff(
        JStudiosV074ExcusePrefill(
          day: item.day,
          fromMinute: item.fromMinute,
          toMinute: item.toMinute,
          netMinutes: item.netMinutes,
          note: item.note,
        ),
      );
    }
  }

  Future<void> _changeStatus(JStudiosV070TimedAbsence item) =>
      WorkspaceEditScope.run(context, () => _changeStatusImpl(item));

  Future<void> _changeStatusImpl(JStudiosV070TimedAbsence item) async {
    final selected = await showSkolaryFloatingSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _t('changeStatus'),
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              for (final status in ['pending', 'excused', 'unexcused'])
                ListTile(
                  leading: Icon(
                    status == item.status
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                  ),
                  title: Text(_t(status)),
                  onTap: () => Navigator.pop(ctx, status),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || selected == item.status || !mounted) {
      return;
    }
    try {
      await _store!.changeTimedAbsenceStatus(item.id, selected);
      await _refresh();
    } catch (e) {
      _showError(e);
    }
  }

  List<JStudiosV070TimedAbsence> get _visibleRecords {
    final records = _events
        .where(
          (event) => _recordsFilter == 'all' || event.status == _recordsFilter,
        )
        .toList();
    records.sort((a, b) {
      final date = a.day.compareTo(b.day);
      final time = a.fromMinute.compareTo(b.fromMinute);
      final comparison = date == 0 ? time : date;
      return _recordsNewestFirst ? -comparison : comparison;
    });
    return records;
  }

  Widget _records(BuildContext context) => ListView(
    key: const ValueKey('v070-absence-records'),
    padding: const EdgeInsets.fromLTRB(18, 8, 18, 150),
    children: [
      Text(_t('minuteRecords'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      Wrap(
        spacing: 7,
        runSpacing: 6,
        children: [
          for (final filter in ['all', 'pending', 'excused', 'unexcused'])
            FilterChip(
              label: Text(
                filter == 'all'
                    ? JStudiosV075RC2Locale.text(
                        widget.settings.effectiveLanguage,
                        'all',
                      )
                    : _t(filter),
              ),
              selected: _recordsFilter == filter,
              onSelected: (_) => setState(() => _recordsFilter = filter),
            ),
        ],
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () =>
              setState(() => _recordsNewestFirst = !_recordsNewestFirst),
          icon: Icon(
            _recordsNewestFirst
                ? Icons.arrow_downward_rounded
                : Icons.arrow_upward_rounded,
            size: 16,
          ),
          label: Text(
            JStudiosV075RC2Locale.text(
              widget.settings.effectiveLanguage,
              _recordsNewestFirst ? 'newest' : 'oldest',
            ),
          ),
        ),
      ),
      for (final item in _visibleRecords)
        Card(
          child: ListTile(
            leading: Icon(
              Icons.circle,
              size: 12,
              color: switch (item.status) {
                'excused' => const Color(0xFF65C99D),
                'pending' => const Color(0xFFFFC36B),
                'unexcused' => const Color(0xFFE97E83),
                _ => Theme.of(context).colorScheme.onSurfaceVariant,
              },
            ),
            onTap: () => _openRecordActions(item),
            title: Text(
              '${_date(item.day)} · ${_clock(item.fromMinute)}–${_clock(item.toMinute)}',
            ),
            subtitle: Text(
              '${_minutes(item.netMinutes)} · ${_t(item.status)}'
              '${item.note.isEmpty ? '' : '\n${item.note}'}',
            ),
            isThreeLine: item.note.isNotEmpty,
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: _t('delete'),
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(_t('delete')),
                    content: Text(_t('deleteWarning')),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(_t('cancel')),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(_t('delete')),
                      ),
                    ],
                  ),
                );
                if (confirmed != true || !mounted) {
                  return;
                }
                try {
                  await _store!.deleteTimedAbsence(item.id);
                  await _refresh();
                } catch (e) {
                  _showError(e);
                }
              },
            ),
          ),
        ),
      if (_visibleRecords.isEmpty) Text(_t('noMinuteRecords')),
    ],
  );

  Widget _content(BuildContext context, {bool compactFlex = false}) => Column(
    children: [
      if (!compactFlex)
        LayoutBuilder(
          builder: (context, layout) {
            if (layout.maxWidth < 600) {
              // Slab/Cover: ONE navigable row, never a three-row column.
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
                child: Row(
                  children: [
                    for (final (id, label) in [
                      ('calendar', 'Plan'),
                      ('records', 'Fehlzeiten'),
                      ('legacy', 'Historie'),
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: JStudiosV072GlassPanel(
                            selected: _view == id,
                            padding: EdgeInsets.zero,
                            radius: 13,
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: ValueKey('v074-slab-tab-$id'),
                                borderRadius: BorderRadius.circular(13),
                                onTap: () => _selectView(id),
                                child: SizedBox(
                                  height: 42,
                                  child: Center(
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 2),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 7,
                runSpacing: 2,
                children: [
                  for (final (id, label) in [
                    ('calendar', _t('timetable')),
                    ('records', _t('minuteRecords')),
                    ('legacy', _t('legacyRecords')),
                  ])
                    ChoiceChip(
                      label: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      selected: _view == id,
                      onSelected: (_) => _selectView(id),
                    ),
                ],
              ),
            );
          },
        ),
      Expanded(
        child: switch (_view) {
          'records' => _records(context),
          'legacy' => JStudiosV075AbsenceHistory(
            timed: _historyEvents,
            legacy: _legacyAttendance,
            semester: widget.settings.defaultSemester,
            translate: _t,
            language: widget.settings.effectiveLanguage,
            onSelectTimed: (item) => unawaited(_openRecordActions(item)),
            onManageLegacy: () {
              unawaited(
                Navigator.of(context)
                    .push(
                      MaterialPageRoute<void>(
                        builder: (ctx) => Scaffold(
                          appBar: AppBar(
                            title: Text(_u(CalendarUiMessage.olderAbsences)),
                          ),
                          body: JStudiosV060Absences(
                            user: widget.user,
                            settings: widget.settings,
                          ),
                        ),
                      ),
                    )
                    .then((_) {
                      if (mounted) {
                        unawaited(_refresh());
                      }
                    }),
              );
            },
          ),
          _ => AnimatedSwitcher(
            duration:
                widget.settings.reduceMotion ||
                    MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            child: SizedBox.expand(
              key: ValueKey(
                'v071-view-${compactFlex
                    ? 'flex'
                    : _showFullWeek
                    ? 'week'
                    : 'day'}',
              ),
              child: _calendarBody(context, forceDay: compactFlex),
            ),
          ),
        },
      ),
    ],
  );

  Widget _flexHeader(BuildContext context, {required bool tabletop}) {
    final colors = Theme.of(context).colorScheme;
    final selectedSlots = _week[_selectedDay.weekday - 1] ?? const [];
    final classes = selectedSlots.where((slot) => slot.isAssigned).toList();
    return LayoutBuilder(
      builder: (context, limits) {
        final narrow = limits.maxWidth < 455;
        // Wide screens already expose the same controls in the global AppBar.
        // Never render two identical KW selectors in the same scene.
        final showLocalWeekControls = widget.weekSelection == null;
        final weekControls = JStudiosV072WeekNavigation(
          language: widget.settings.effectiveLanguage,
          compact: true,
          day: _selectedDay,
          previousLabel: _t('previousWeek'),
          nextLabel: _t('nextWeek'),
          dateLabel: _t('chooseDate'),
          onPrevious: () => unawaited(_moveWeek(-1)),
          onNext: () => unawaited(_moveWeek(1)),
          onPickDate: () => unawaited(_pickDate()),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The collapsed Glass-Rail handle floats over the LEFT side.
            // Only the heading row reserves space, never the entire canvas.
            Padding(
              padding: EdgeInsets.only(
                left: widget.weekSelection == null ? 0 : 66,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_month_rounded,
                    color: colors.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _t('myWeek'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (!narrow && showLocalWeekControls) weekControls,
                ],
              ),
            ),
            if (narrow && showLocalWeekControls) ...[
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerLeft, child: weekControls),
            ],
            const SizedBox(height: 6),
            Text(
              _date(_selectedDay),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 9),
            _dayStrip(context),
            const SizedBox(height: 8),
            ...[
              // Every folded posture needs access to the minute records.
              // There is no horizontal clipped strip: secondary views and
              // actions are exposed via a real menu with complete labels.
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _view == 'calendar'
                          ? _t('timetable')
                          : _view == 'records'
                          ? _t('minuteRecords')
                          : _t('legacyRecords'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: _u(CalendarUiMessage.viewActions),
                    icon: const Icon(Icons.more_horiz_rounded),
                    onSelected: (value) {
                      if (value == 'today') {
                        unawaited(_selectDay(DateTime.now(), reload: true));
                      } else if (value == 'template') {
                        unawaited(_chooseTemplate());
                      } else if (value == 'absence') {
                        unawaited(_absenceEditor(_selectedDay, null));
                      } else {
                        _selectView(value);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'calendar',
                        child: Text(_t('timetable')),
                      ),
                      PopupMenuItem(
                        value: 'records',
                        child: Text(_t('minuteRecords')),
                      ),
                      PopupMenuItem(
                        value: 'legacy',
                        child: Text(_t('legacyRecords')),
                      ),
                      PopupMenuItem(
                        value: 'template',
                        child: Text(_t('templates')),
                      ),
                      PopupMenuItem(value: 'today', child: Text(_t('today'))),
                      PopupMenuItem(
                        value: 'absence',
                        child: Text(_t('recordAbsence')),
                      ),
                    ],
                  ),
                ],
              ),
            ],
            if (!tabletop) ...[
              const Divider(height: 14),
              Text(
                _u.format(CalendarUiMessage.daySummary, {
                  'count': classes.length,
                  'slots': selectedSlots.length,
                }),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 7),
              Text(
                _u(CalendarUiMessage.selectedDayTeaching),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 5),
              if (classes.isEmpty)
                Text(_u(CalendarUiMessage.noAssigned))
              else
                for (final block in JStudiosV073LessonBlocks.collect(classes))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: JStudiosV072GlassPanel(
                      radius: 15,
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          Text(
                            '${_clock(block.startMinute)}–'
                            '${_clock(block.endMinute)}',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: SubjectLabel(
                              _subject(block.first.subjectId)?.name ?? '',
                              _subjectLabels[block.first.subjectId]?.subject,
                            ),
                          ),
                          if (block.isMultiple)
                            Text(
                              '${block.slots.length}×',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                        ],
                      ),
                    ),
                  ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: () => unawaited(_absenceEditor(_selectedDay, null)),
                icon: const Icon(Icons.person_off_outlined),
                label: Text(_t('recordAbsence')),
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!),
              const SizedBox(height: 14),
              FilledButton(onPressed: _refresh, child: Text(_t('retry'))),
            ],
          ),
        ),
      );
    }
    final posture = JStudiosV046Posture.detect(
      MediaQuery.displayFeaturesOf(context),
    );
    final folded = posture != JStudiosFlexPosture.normal;
    final tabletop = posture == JStudiosFlexPosture.tabletop;
    return JStudiosV047AdaptivePanes(
      oled: widget.settings.themeMode == AppThemeMode.oled,
      controlsFill: true,
      information: _flexHeader(context, tabletop: tabletop),
      controls: _content(context, compactFlex: folded),
      fallback: _content(context),
    );
  }
}

class JStudiosV070Strings {
  const JStudiosV070Strings._();
  static String text(String language, String key) {
    final translated = _values[language]?[key];
    return translated ?? _values['de']?[key] ?? key;
  }

  // Every newly visible v0.7.0 label is explicitly translated in all
  // seven supported languages; unsupported device locales use German.
  static const _values = <String, Map<String, String>>{
    'de': {
      'time': 'Zeit',
      'changeStatus': 'Status ändern',
      'subjectColor': 'Fachfarbe',
      'timetable': 'Stundenplan',
      'myWeek': 'Meine Woche',
      'today': 'Heute',
      'monday': 'Montag',
      'tuesday': 'Dienstag',
      'wednesday': 'Mittwoch',
      'thursday': 'Donnerstag',
      'friday': 'Freitag',
      'saturday': 'Samstag',
      'sunday': 'Sonntag',
      'previousWeek': 'Vorige Woche',
      'nextWeek': 'Nächste Woche',
      'chooseDate': 'Datum wählen',
      'templates': 'Wochenvorlagen',
      'duplicateTemplate': 'Vorlage duplizieren',
      'templateName': 'Vorlagenname',
      'addLesson': 'Stunde hinzufügen',
      'editLesson': 'Stunde bearbeiten',
      'unassigned': 'Fach zuweisen',
      'subject': 'Fach',
      'from': 'Von',
      'until': 'Bis',
      'room': 'Raum',
      'teacher': 'Lehrkraft',
      'onlyThisDay': 'Nur dieses Datum ändern',
      'otherwiseTemplate': 'Sonst wird die Wochenvorlage geändert',
      'save': 'Speichern',
      'cancel': 'Abbrechen',
      'delete': 'Löschen',
      'continue': 'Weiter',
      'fullLesson': 'Ganze Stunde',
      'fullDay': 'Ganzer Schultag',
      'enterTime': 'Uhrzeit eingeben',
      'recordAbsence': 'Fehlzeit erfassen',
      'netTime': 'Netto-Unterrichtszeit',
      'outsideTime': 'Minuten außerhalb des Unterrichts',
      'noLessonTime': 'Keine anrechenbare Unterrichtszeit',
      'kind': 'Art',
      'absence': 'Fehlzeit',
      'late': 'Verspätung',
      'status': 'Status',
      'pending': 'Noch offen',
      'excused': 'Entschuldigt',
      'unexcused': 'Unentschuldigt',
      'note': 'Notiz (optional)',
      'break': 'Pause · zählt nicht',
      'noLessons': 'Keine Stunden geplant',
      'resetOverride': 'Tagesabweichung zurücksetzen',
      'dayView': 'Tagesansicht',
      'weekView': 'Wochenansicht',
      'shortDayView': 'Tag',
      'shortWeekView': 'Woche',
      'minuteRecords': 'Minutengenaue Fehlzeiten',
      'legacyRecords': 'Bisherige Fehlzeiten',
      'noMinuteRecords': 'Noch keine minutengenauen Fehlzeiten.',
      'deleteWarning': 'Diese Fehlzeit wirklich löschen?',
      'flexHint': 'Zeitplan und Eingaben passen sich dem Falz an.',
      'retry': 'Erneut versuchen',
      'lesson': 'Unterricht',
    },
    'en': {
      'time': 'Time',
      'changeStatus': 'Change status',
      'subjectColor': 'Subject colour',
      'timetable': 'Timetable',
      'myWeek': 'My week',
      'today': 'Today',
      'monday': 'Monday',
      'tuesday': 'Tuesday',
      'wednesday': 'Wednesday',
      'thursday': 'Thursday',
      'friday': 'Friday',
      'saturday': 'Saturday',
      'sunday': 'Sunday',
      'previousWeek': 'Previous week',
      'nextWeek': 'Next week',
      'chooseDate': 'Choose date',
      'templates': 'Week templates',
      'duplicateTemplate': 'Duplicate template',
      'templateName': 'Template name',
      'addLesson': 'Add lesson',
      'editLesson': 'Edit lesson',
      'unassigned': 'Assign subject',
      'subject': 'Subject',
      'from': 'From',
      'until': 'Until',
      'room': 'Room',
      'teacher': 'Teacher',
      'onlyThisDay': 'Change only this date',
      'otherwiseTemplate': 'Otherwise the weekly template is changed',
      'save': 'Save',
      'cancel': 'Cancel',
      'delete': 'Delete',
      'continue': 'Continue',
      'fullLesson': 'Full lesson',
      'fullDay': 'Full school day',
      'enterTime': 'Enter time',
      'recordAbsence': 'Record absence',
      'netTime': 'Net lesson time',
      'outsideTime': 'minutes outside lessons',
      'noLessonTime': 'No lesson time to count toward this absence',
      'kind': 'Type',
      'absence': 'Absence',
      'late': 'Late arrival',
      'status': 'Status',
      'pending': 'Pending',
      'excused': 'Excused',
      'unexcused': 'Unexcused',
      'note': 'Note (optional)',
      'break': 'Break · not counted',
      'noLessons': 'No lessons scheduled',
      'resetOverride': 'Reset day exception',
      'dayView': 'Day view',
      'weekView': 'Week view',
      'shortDayView': 'Day',
      'shortWeekView': 'Week',
      'minuteRecords': 'Timed absences',
      'legacyRecords': 'Earlier absences',
      'noMinuteRecords': 'No timed absences yet.',
      'deleteWarning': 'Delete this absence?',
      'flexHint': 'Schedule and controls adjust to the fold.',
      'retry': 'Try again',
      'lesson': 'Lesson',
    },
    'lb': {
      'time': 'Zäit',
      'changeStatus': 'Status änneren',
      'subjectColor': 'Fachfaarf',
      'timetable': 'Stonneplang',
      'myWeek': 'Meng Woch',
      'today': 'Haut',
      'monday': 'Méindeg',
      'tuesday': 'Dënschdeg',
      'wednesday': 'Mëttwoch',
      'thursday': 'Donneschdeg',
      'friday': 'Freideg',
      'saturday': 'Samschdeg',
      'sunday': 'Sonndeg',
      'previousWeek': 'Viregt Woch',
      'nextWeek': 'Nächst Woch',
      'chooseDate': 'Datum auswielen',
      'templates': 'Wochevirlagen',
      'duplicateTemplate': 'Virlag kopéieren',
      'templateName': 'Numm vun der Virlag',
      'addLesson': 'Stonn derbäisetzen',
      'editLesson': 'Stonn änneren',
      'unassigned': 'Fach zouweisen',
      'subject': 'Fach',
      'from': 'Vun',
      'until': 'Bis',
      'room': 'Sall',
      'teacher': 'Enseignant',
      'onlyThisDay': 'Nëmmen dësen Dag änneren',
      'otherwiseTemplate': 'Soss gëtt d’Wochevirlag geännert',
      'save': 'Späicheren',
      'cancel': 'Ofbriechen',
      'delete': 'Läschen',
      'continue': 'Weider',
      'fullLesson': 'Ganz Stonn',
      'fullDay': 'Ganze Schouldag',
      'enterTime': 'Auerzäit aginn',
      'recordAbsence': 'Absenz androen',
      'netTime': 'Netto-Unterrechtszäit',
      'outsideTime': 'Minutten ausserhalb vum Unterrecht',
      'noLessonTime': 'Keng urechenbar Unterrechtszäit',
      'kind': 'Aart',
      'absence': 'Absenz',
      'late': 'Verspéidung',
      'status': 'Status',
      'pending': 'Nach op',
      'excused': 'Entschëllegt',
      'unexcused': 'Net entschëllegt',
      'note': 'Notiz (optional)',
      'break': 'Paus · zielt net',
      'noLessons': 'Keng Stonne geplangt',
      'resetOverride': 'Dagesausnam zerécksetzen',
      'dayView': 'Dagesusiicht',
      'weekView': 'Wochesiicht',
      'shortDayView': 'Dag',
      'shortWeekView': 'Woch',
      'minuteRecords': 'Absenzen op d\'Minutt',
      'legacyRecords': 'Fréier Absenzen',
      'noMinuteRecords': 'Nach keng Absenzen op d\'Minutt.',
      'deleteWarning': 'Dës Absenz wierklech läschen?',
      'flexHint': 'Plang an Elementer passen sech un d\'Falt vum Apparat un.',
      'retry': 'Nach eemol probéieren',
      'lesson': 'Unterrecht',
    },
    'ru': {
      'time': 'Время',
      'changeStatus': 'Изменить статус',
      'subjectColor': 'Цвет предмета',
      'timetable': 'Расписание',
      'myWeek': 'Моя неделя',
      'today': 'Сегодня',
      'monday': 'Понедельник',
      'tuesday': 'Вторник',
      'wednesday': 'Среда',
      'thursday': 'Четверг',
      'friday': 'Пятница',
      'saturday': 'Суббота',
      'sunday': 'Воскресенье',
      'previousWeek': 'Предыдущая неделя',
      'nextWeek': 'Следующая неделя',
      'chooseDate': 'Выбрать дату',
      'templates': 'Шаблоны недель',
      'duplicateTemplate': 'Копировать шаблон',
      'templateName': 'Название шаблона',
      'addLesson': 'Добавить урок',
      'editLesson': 'Изменить урок',
      'unassigned': 'Выбрать предмет',
      'subject': 'Предмет',
      'from': 'С',
      'until': 'До',
      'room': 'Кабинет',
      'teacher': 'Учитель',
      'onlyThisDay': 'Изменить только этот день',
      'otherwiseTemplate': 'Иначе изменится шаблон недели',
      'save': 'Сохранить',
      'cancel': 'Отмена',
      'delete': 'Удалить',
      'continue': 'Далее',
      'fullLesson': 'Весь урок',
      'fullDay': 'Весь учебный день',
      'enterTime': 'Ввести время',
      'recordAbsence': 'Добавить пропуск',
      'netTime': 'Чистое учебное время',
      'outsideTime': 'минут вне уроков',
      'noLessonTime': 'Нет учитываемого учебного времени',
      'kind': 'Тип',
      'absence': 'Пропуск',
      'late': 'Опоздание',
      'status': 'Статус',
      'pending': 'Статус открыт',
      'excused': 'По уважительной причине',
      'unexcused': 'Без уважительной причины',
      'note': 'Примечание (необязательно)',
      'break': 'Перемена · не считается',
      'noLessons': 'Нет уроков',
      'resetOverride': 'Сбросить исключение',
      'dayView': 'День',
      'weekView': 'Неделя',
      'shortDayView': 'День',
      'shortWeekView': 'Неделя',
      'minuteRecords': 'Поминуточные пропуски',
      'legacyRecords': 'Прежние пропуски',
      'noMinuteRecords': 'Нет поминутных пропусков.',
      'deleteWarning': 'Удалить этот пропуск?',
      'flexHint':
          'Расписание и элементы управления подстраиваются под сгиб экрана.',
      'retry': 'Повторить',
      'lesson': 'Урок',
    },
    'pl': {
      'time': 'Czas',
      'changeStatus': 'Zmień status',
      'subjectColor': 'Kolor przedmiotu',
      'timetable': 'Plan lekcji',
      'myWeek': 'Mój tydzień',
      'today': 'Dzisiaj',
      'monday': 'Poniedziałek',
      'tuesday': 'Wtorek',
      'wednesday': 'Środa',
      'thursday': 'Czwartek',
      'friday': 'Piątek',
      'saturday': 'Sobota',
      'sunday': 'Niedziela',
      'previousWeek': 'Poprzedni tydzień',
      'nextWeek': 'Następny tydzień',
      'chooseDate': 'Wybierz datę',
      'templates': 'Szablony tygodnia',
      'duplicateTemplate': 'Kopiuj szablon',
      'templateName': 'Nazwa szablonu',
      'addLesson': 'Dodaj lekcję',
      'editLesson': 'Edytuj lekcję',
      'unassigned': 'Przypisz przedmiot',
      'subject': 'Przedmiot',
      'from': 'Od',
      'until': 'Do',
      'room': 'Sala',
      'teacher': 'Nauczyciel',
      'onlyThisDay': 'Zmień tylko ten dzień',
      'otherwiseTemplate': 'W innym razie zmienisz szablon tygodnia',
      'save': 'Zapisz',
      'cancel': 'Anuluj',
      'delete': 'Usuń',
      'continue': 'Dalej',
      'fullLesson': 'Cała lekcja',
      'fullDay': 'Cały dzień szkolny',
      'enterTime': 'Wpisz godziny',
      'recordAbsence': 'Dodaj nieobecność',
      'netTime': 'Czas lekcji netto',
      'outsideTime': 'minut poza lekcjami',
      'noLessonTime': 'Brak czasu lekcji wliczanego do nieobecności',
      'kind': 'Typ',
      'absence': 'Nieobecność',
      'late': 'Spóźnienie',
      'status': 'Status',
      'pending': 'Oczekuje',
      'excused': 'Usprawiedliwiona',
      'unexcused': 'Nieusprawiedliwiona',
      'note': 'Notatka (opcjonalnie)',
      'break': 'Przerwa · nie liczy się',
      'noLessons': 'Brak zaplanowanych lekcji',
      'resetOverride': 'Usuń wyjątek dnia',
      'dayView': 'Dzień',
      'weekView': 'Tydzień',
      'shortDayView': 'Dzień',
      'shortWeekView': 'Tydzień',
      'minuteRecords': 'Nieobecności minutowe',
      'legacyRecords': 'Dotychczasowe nieobecności',
      'noMinuteRecords': 'Brak nieobecności minutowych.',
      'deleteWarning': 'Czy na pewno usunąć tę nieobecność?',
      'flexHint': 'Plan i elementy sterujące dopasowują się do zgięcia ekranu.',
      'retry': 'Spróbuj ponownie',
      'lesson': 'Lekcja',
    },
    'tr': {
      'time': 'Saat',
      'changeStatus': 'Durumu değiştir',
      'subjectColor': 'Ders rengi',
      'timetable': 'Ders programı',
      'myWeek': 'Haftam',
      'today': 'Bugün',
      'monday': 'Pazartesi',
      'tuesday': 'Salı',
      'wednesday': 'Çarşamba',
      'thursday': 'Perşembe',
      'friday': 'Cuma',
      'saturday': 'Cumartesi',
      'sunday': 'Pazar',
      'previousWeek': 'Önceki hafta',
      'nextWeek': 'Sonraki hafta',
      'chooseDate': 'Tarih seç',
      'templates': 'Haftalık şablonlar',
      'duplicateTemplate': 'Şablonu kopyala',
      'templateName': 'Şablon adı',
      'addLesson': 'Ders ekle',
      'editLesson': 'Dersi düzenle',
      'unassigned': 'Ders seç',
      'subject': 'Ders',
      'from': 'Başlangıç',
      'until': 'Bitiş',
      'room': 'Derslik',
      'teacher': 'Öğretmen',
      'onlyThisDay': 'Yalnız bu günü değiştir',
      'otherwiseTemplate': 'Aksi halde haftalık şablon değişir',
      'save': 'Kaydet',
      'cancel': 'İptal',
      'delete': 'Sil',
      'continue': 'Devam',
      'fullLesson': 'Tüm ders',
      'fullDay': 'Tüm okul günü',
      'enterTime': 'Saat gir',
      'recordAbsence': 'Devamsızlık ekle',
      'netTime': 'Net ders süresi',
      'outsideTime': 'ders dışı dakika',
      'noLessonTime': 'Sayılabilir ders süresi yok',
      'kind': 'Tür',
      'absence': 'Devamsızlık',
      'late': 'Geç kalma',
      'status': 'Durum',
      'pending': 'Beklemede',
      'excused': 'Mazeretli',
      'unexcused': 'Mazeretsiz',
      'note': 'Not (isteğe bağlı)',
      'break': 'Teneffüs · sayılmaz',
      'noLessons': 'Planlı ders yok',
      'resetOverride': 'Gün istisnasını sıfırla',
      'dayView': 'Gün',
      'weekView': 'Hafta',
      'shortDayView': 'Gün',
      'shortWeekView': 'Hafta',
      'minuteRecords': 'Dakika bazlı devamsızlık',
      'legacyRecords': 'Önceki devamsızlıklar',
      'noMinuteRecords': 'Henüz dakika bazlı devamsızlık kaydı yok.',
      'deleteWarning': 'Bu devamsızlık kaydı gerçekten silinsin mi?',
      'flexHint': 'Program ve kontroller katlanma konumuna uyum sağlar.',
      'retry': 'Yeniden dene',
      'lesson': 'Ders',
    },
    'uk': {
      'time': 'Час',
      'changeStatus': 'Змінити статус',
      'subjectColor': 'Колір предмета',
      'timetable': 'Розклад',
      'myWeek': 'Мій тиждень',
      'today': 'Сьогодні',
      'monday': 'Понеділок',
      'tuesday': 'Вівторок',
      'wednesday': 'Середа',
      'thursday': 'Четвер',
      'friday': 'П’ятниця',
      'saturday': 'Субота',
      'sunday': 'Неділя',
      'previousWeek': 'Попередній тиждень',
      'nextWeek': 'Наступний тиждень',
      'chooseDate': 'Обрати дату',
      'templates': 'Шаблони тижнів',
      'duplicateTemplate': 'Копіювати шаблон',
      'templateName': 'Назва шаблону',
      'addLesson': 'Додати урок',
      'editLesson': 'Змінити урок',
      'unassigned': 'Обрати предмет',
      'subject': 'Предмет',
      'from': 'Від',
      'until': 'До',
      'room': 'Кабінет',
      'teacher': 'Вчитель',
      'onlyThisDay': 'Змінити лише цей день',
      'otherwiseTemplate': 'Інакше зміниться шаблон тижня',
      'save': 'Зберегти',
      'cancel': 'Скасувати',
      'delete': 'Видалити',
      'continue': 'Далі',
      'fullLesson': 'Весь урок',
      'fullDay': 'Весь навчальний день',
      'enterTime': 'Ввести час',
      'recordAbsence': 'Додати пропуск',
      'netTime': 'Чистий навчальний час',
      'outsideTime': 'хвилин поза уроками',
      'noLessonTime': 'Немає навчального часу, що зараховується до пропусків',
      'kind': 'Тип',
      'absence': 'Пропуск',
      'late': 'Запізнення',
      'status': 'Статус',
      'pending': 'Очікує',
      'excused': 'Поважна',
      'unexcused': 'Без поважної причини',
      'note': 'Примітка',
      'break': 'Перерва · не рахується',
      'noLessons': 'Уроків немає',
      'resetOverride': 'Скинути виняток дня',
      'dayView': 'День',
      'weekView': 'Тиждень',
      'shortDayView': 'День',
      'shortWeekView': 'Тиждень',
      'minuteRecords': 'Похвилинні пропуски',
      'legacyRecords': 'Попередні записи',
      'noMinuteRecords': 'Поки немає записів.',
      'deleteWarning': 'Видалити цей пропуск?',
      'flexHint': 'Розклад підлаштовується під згин.',
      'retry': 'Повторити',
      'lesson': 'Урок',
    },
  };
}
