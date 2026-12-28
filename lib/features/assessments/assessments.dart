import '../../shared/widgets/subject_label.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/workspace_edit_gate.dart';

import '../../core/app_settings.dart';
import '../../core/microsoft_auth.dart';
import '../../data/school_repository.dart';
import '../../shared/widgets/clock_input.dart';
import '../../shared/l10n/calendar_ui_strings.dart';
import '../../shared/l10n/assessment_ui_strings.dart';
import '../../shared/widgets/subject_picker.dart';

/// Offline school tests and exams, linked to the timetable by date, subject
/// and time interval. Does not create, edit or delete any marks/grades.
class JStudiosV074Assessments extends StatefulWidget {
  const JStudiosV074Assessments({
    super.key,
    required this.user,
    required this.settings,
  });
  final MicrosoftUser user;
  final AppSettingsController settings;
  @override
  State<JStudiosV074Assessments> createState() =>
      _JStudiosV074AssessmentsState();
}

class _JStudiosV074AssessmentsState extends State<JStudiosV074Assessments> {
  JStudiosSchoolRepository? _repository;
  JStudiosV070Store? _store;
  List<JStudiosSubject> _subjects = [];
  List<JStudiosV074Assessment> _items = [];
  Map<int, ({String subject, String teacher})> _subjectLabels = {};
  Map<int, int> _subjectColors = {};
  String? _error;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final repo = await JStudiosSchoolRepository.open(
        tenantId: widget.user.tenantId,
        userId: widget.user.id,
      );
      if (!mounted) {
        await repo.close();
        return;
      }
      _repository = repo;
      _store = JStudiosV070Store(repo);
      await _reload();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _reload() async {
    final repo = _repository;
    final store = _store;
    if (repo == null || store == null) {
      return;
    }
    try {
      final subjects = await repo.subjects();
      final colors = await store.subjectColors();
      final labels = await store.subjectLabels();
      final items = await store.assessments(
        semester: widget.settings.defaultSemester,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _subjects = subjects;
        _items = items;
        _subjectColors = colors;
        _subjectLabels = labels;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    final repo = _repository;
    if (repo != null) {
      unawaited(repo.close());
    }
    super.dispose();
  }

  AssessmentUiStrings get _u =>
      AssessmentUiStrings(widget.settings.effectiveLanguage);

  String _subject(int id) {
    for (final item in _subjects) {
      if (item.id == id) {
        return item.name;
      }
    }
    return _u.format(AssessmentUiMessage.subject, {'id': id});
  }

  String _date(DateTime d) =>
      CalendarUiStrings(widget.settings.effectiveLanguage).date(d);
  static String _clock(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:'
      '${(m % 60).toString().padLeft(2, '0')}';

  Future<void> _edit([JStudiosV074Assessment? original]) =>
      WorkspaceEditScope.run(context, () => _editImpl(original));

  Future<void> _editImpl([JStudiosV074Assessment? original]) async {
    final choices = _subjects
        .where(
          (s) =>
              s.availableIn(widget.settings.defaultSemester) ||
              s.id == original?.subjectId,
        )
        .toList();
    if (_store == null || choices.isEmpty) {
      return;
    }
    var date = original?.day ?? DateTime.now();
    var subjectId = original?.subjectId ?? choices.first.id;
    var start = original?.fromMinute ?? 7 * 60 + 50;
    var end = original?.toMinute ?? 9 * 60 + 20;
    var kind = original?.kind ?? 'exam';
    var titleText = original?.title ?? '';
    var notesText = original?.notes ?? '';
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(
              original == null
                  ? _u(AssessmentUiMessage.create)
                  : _u(AssessmentUiMessage.edit),
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('v075-rc3-assessment-subject'),
                      icon: const Icon(Icons.menu_book_outlined),
                      label: SubjectLabel(
                        _subject(subjectId),
                        _subjectLabels[subjectId]?.subject,
                      ),
                      onPressed: () async {
                        final chosen = await JStudiosV075SubjectPicker.show(
                          dialogContext,
                          subjects: choices,
                          labels: _subjectLabels,
                          language: widget.settings.effectiveLanguage,
                          colors: _subjectColors,
                          selected: subjectId,
                        );
                        if (chosen?.id != null && context.mounted) {
                          update(() => subjectId = chosen!.id!);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(
                          value: 'exam',
                          label: Text(_u(AssessmentUiMessage.exam)),
                        ),
                        ButtonSegment(
                          value: 'test',
                          label: Text(_u(AssessmentUiMessage.test)),
                        ),
                      ],
                      selected: {kind},
                      onSelectionChanged: (s) => update(() => kind = s.first),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_month),
                      label: Text(_date(date)),
                      onPressed: () async {
                        final d = await showDatePicker(
                          context: dialogContext,
                          firstDate: DateTime(2010),
                          lastDate: DateTime(2100),
                          initialDate: date,
                        );
                        if (d != null && context.mounted) {
                          update(() => date = d);
                        }
                      },
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            onPressed: () async {
                              final next = await JStudiosV074ClockInput.show(
                                dialogContext,
                                start,
                                label: _u(AssessmentUiMessage.start),
                                language: widget.settings.effectiveLanguage,
                              );
                              if (next != null && context.mounted) {
                                update(() => start = next);
                              }
                            },
                            child: Text(
                              _u.format(AssessmentUiMessage.from, {
                                'time': _clock(start),
                              }),
                            ),
                          ),
                        ),
                        Expanded(
                          child: TextButton(
                            onPressed: () async {
                              final next = await JStudiosV074ClockInput.show(
                                dialogContext,
                                end,
                                label: _u(AssessmentUiMessage.end),
                                language: widget.settings.effectiveLanguage,
                              );
                              if (next != null && context.mounted) {
                                update(() => end = next);
                              }
                            },
                            child: Text(
                              _u.format(AssessmentUiMessage.until, {
                                'time': _clock(end),
                              }),
                            ),
                          ),
                        ),
                      ],
                    ),
                    TextFormField(
                      initialValue: titleText,
                      maxLength: 90,
                      onChanged: (value) => titleText = value,
                      decoration: InputDecoration(
                        labelText: _u(AssessmentUiMessage.title),
                      ),
                    ),
                    TextFormField(
                      initialValue: notesText,
                      maxLength: 800,
                      maxLines: 3,
                      onChanged: (value) => notesText = value,
                      decoration: InputDecoration(
                        labelText: _u(AssessmentUiMessage.notes),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_u(AssessmentUiMessage.cancel)),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(_u(AssessmentUiMessage.save)),
              ),
            ],
          ),
        ),
      );
      if (accepted != true || !mounted) {
        return;
      }
      if (end <= start || titleText.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_u(AssessmentUiMessage.invalid))),
        );
        return;
      }
      await _store!.saveAssessment(
        JStudiosV074Assessment(
          id: original?.id ?? JStudiosV070Store.newId(),
          day: date,
          subjectId: subjectId,
          fromMinute: start,
          toMinute: end,
          kind: kind,
          title: titleText.trim(),
          notes: notesText.trim(),
          semester: widget.settings.defaultSemester,
        ),
      );
      await _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _u.format(AssessmentUiMessage.saveFailed, {'error': e}),
            ),
          ),
        );
      }
    }
  }

  static int compareAppointments(
    JStudiosV074Assessment a,
    JStudiosV074Assessment b,
  ) {
    final dayComparison = a.day.compareTo(b.day);
    return dayComparison != 0
        ? dayComparison
        : a.fromMinute.compareTo(b.fromMinute);
  }

  static bool isPast(JStudiosV074Assessment item, DateTime now) {
    final date = DateTime(item.day.year, item.day.month, item.day.day);
    final today = DateTime(now.year, now.month, now.day);
    if (date.isBefore(today)) {
      return true;
    }
    if (date.isAfter(today)) {
      return false;
    }
    return item.toMinute <= now.hour * 60 + now.minute;
  }

  Future<void> _delete(JStudiosV074Assessment item) =>
      WorkspaceEditScope.run(context, () => _deleteImpl(item));

  Future<void> _deleteImpl(JStudiosV074Assessment item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_u(AssessmentUiMessage.deleteQuestion)),
        content: Text('${_subject(item.subjectId)} – ${item.title}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_u(AssessmentUiMessage.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_u(AssessmentUiMessage.delete)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _store?.deleteAssessment(item.id);
    await _reload();
  }

  Widget _appointmentCard(JStudiosV074Assessment item) {
    final colors = Theme.of(context).colorScheme;
    final subjectColor = Color(
      _subjectColors[item.subjectId] ?? colors.primary.toARGB32(),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        margin: EdgeInsets.zero,
        color: Color.alphaBlend(
          subjectColor.withValues(alpha: 0.12),
          colors.surfaceContainerLow,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: subjectColor.withValues(alpha: 0.70)),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 7,
          ),
          leading: SizedBox(
            width: 34,
            height: 40,
            child: Center(
              child: Icon(
                item.kind == 'exam'
                    ? Icons.assignment_rounded
                    : Icons.quiz_outlined,
                color: colors.onSurface,
              ),
            ),
          ),
          title: SubjectLabel(
            _subject(item.subjectId),
            _subjectLabels[item.subjectId]?.subject,
            suffix:
                ' · ${_u(item.kind == 'exam' ? AssessmentUiMessage.shortExam : AssessmentUiMessage.test)}',
          ),
          subtitle: Text(
            '${_date(item.day)} · '
            '${_clock(item.fromMinute)}–${_clock(item.toMinute)}'
            '\n${item.title}${item.notes.isEmpty ? '' : '\n${item.notes}'}',
          ),
          isThreeLine: item.notes.isNotEmpty,
          onTap: () => _edit(item),
          trailing: IconButton(
            tooltip: _u(AssessmentUiMessage.deleteTooltip),
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _delete(item),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final upcoming = _items.where((e) => !isPast(e, now)).toList()
      ..sort(compareAppointments);
    final archive = _items.where((e) => isPast(e, now)).toList()
      ..sort((a, b) => compareAppointments(b, a));
    return ListView(
      key: const ValueKey('v074-assessments-page'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 150),
      children: [
        Text(
          _u(AssessmentUiMessage.heading),
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 6),
        Text(_u(AssessmentUiMessage.hint)),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed:
                _loading ||
                    !_subjects.any(
                      (s) => s.availableIn(widget.settings.defaultSemester),
                    )
                ? null
                : () => _edit(),
            icon: const Icon(Icons.add_rounded),
            label: Text(_u(AssessmentUiMessage.add)),
          ),
        ),
        const SizedBox(height: 18),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(20),
            child: CircularProgressIndicator(),
          ),
        if (_error != null)
          Text(
            _u.format(AssessmentUiMessage.loadError, {'error': _error!}),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!_loading && upcoming.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_u(AssessmentUiMessage.empty)),
          ),
        for (final item in upcoming) _appointmentCard(item),
        if (archive.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExpansionTile(
              key: const ValueKey('v075-rc3-assessment-archive'),
              initiallyExpanded: false,
              title: Text(
                _u.format(AssessmentUiMessage.archive, {
                  'count': archive.length,
                }),
              ),
              leading: const Icon(Icons.inventory_2_outlined),
              children: [for (final item in archive) _appointmentCard(item)],
            ),
          ),
      ],
    );
  }
}
