import '../../shared/widgets/subject_label.dart';
import '../../shared/design/workspace_header.dart';
import '../../shared/widgets/floating_modal_sheet.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/workspace_edit_gate.dart';

import '../../core/app_settings.dart';
import '../../core/app_strings.dart';
import '../../core/microsoft_auth.dart';
import '../../shared/layout/flex_layout.dart';
import '../../data/school_repository.dart';
import '../../domain/grade_calculator.dart';
import '../timetable/calendar_page.dart';
import '../settings/color_settings.dart';
import '../../domain/legacy_grade_notation.dart';
import 'report_grade_picker.dart';
import '../../domain/grade_notation.dart';

/// v0.5.1: three separate workspaces sharing only the data model:
/// 1 Grades (provisional records), 3 Reports (official grades), 4 Subjects.
/// No fake grades, no cloud synchronization.
class JStudiosV050SchoolWorkspace extends StatefulWidget {
  const JStudiosV050SchoolWorkspace({
    super.key,
    required this.index,
    required this.user,
    required this.settings,
    required this.texts,
    this.repository,
    this.syncGeneration = (0, 0, 0),
  }) : assert(index == 1 || index == 3 || index == 4);

  final (int, int, int) syncGeneration;
  final int index;
  final MicrosoftUser user;
  final AppSettingsController settings;
  final AppStrings texts;
  final JStudiosSchoolRepository? repository;

  @override
  State<JStudiosV050SchoolWorkspace> createState() =>
      _JStudiosV050SchoolWorkspaceState();
}

class _JStudiosV050SchoolWorkspaceState
    extends State<JStudiosV050SchoolWorkspace> {
  JStudiosSchoolRepository? _repository;
  bool _ownsRepository = false;
  bool _loading = true;
  String? _error;
  List<JStudiosSubject> _subjects = const [];
  List<JStudiosGrade> _grades = const [];
  List<JStudiosReportGrade> _reportGrades = const [];
  Map<int, int> _subjectColors = {};
  Map<int, ({String teacher, String room})> _subjectDefaults = {};
  Map<int, ({String subject, String teacher})> _subjectLabels = {};
  int? _selectedSubjectId;

  String get _semester => widget.settings.defaultSemester;
  String _t(String key) =>
      _V051Strings.translate(widget.settings.effectiveLanguage, key);

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    JStudiosSchoolRepository? opened;
    try {
      opened =
          widget.repository ??
          await JStudiosSchoolRepository.open(
            tenantId: widget.user.tenantId,
            userId: widget.user.id,
          );
      if (!mounted) {
        if (widget.repository == null) await opened.close();
        return;
      }
      _repository = opened;
      _ownsRepository = widget.repository == null;
      await _reload();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      } else if (opened != null && widget.repository == null) {
        await opened.close();
      }
    }
  }

  int _readGeneration = 0;

  @override
  void didUpdateWidget(JStudiosV050SchoolWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.syncGeneration != oldWidget.syncGeneration) {
      unawaited(_perform(null));
    }
  }

  Future<void> _reload() async {
    final generation = ++_readGeneration;
    final repo = _repository;
    if (repo == null) return;
    final subjects = await repo.subjects();
    final grades = await repo.grades();
    final report = await repo.reportGrades();
    final store = JStudiosV070Store(repo);
    final colors = await store.subjectColors();
    final defaults = await store.subjectDefaults();
    final labels = await store.subjectLabels();
    if (!mounted || generation != _readGeneration) return;
    setState(() {
      _subjects = subjects;
      _grades = grades;
      _reportGrades = report;
      _subjectColors = colors;
      _subjectDefaults = defaults;
      _subjectLabels = labels;
      if (_selectedSubjectId != null &&
          !subjects.any((s) => s.id == _selectedSubjectId)) {
        _selectedSubjectId = null;
      }
      _error = null;
      _loading = false;
    });
  }

  @override
  void dispose() {
    final repo = _repository;
    if (_ownsRepository && repo != null) {
      unawaited(repo.close());
    }
    super.dispose();
  }

  Future<void> _perform(Future<void> Function()? callback) async {
    try {
      if (callback != null) await callback();
      if (mounted) await _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('${_t('error')}: $error')));
    }
  }

  Future<T?> _choose<T>({
    required String title,
    required List<(T, String)> options,
    required T current,
  }) => showSkolaryFloatingSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
              child: Text(
                title,
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
            ),
            for (final (value, label) in options)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Material(
                  color: value == current
                      ? Theme.of(sheetContext).colorScheme.primaryContainer
                            .withValues(alpha: 0.60)
                      : Theme.of(sheetContext).colorScheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    title: value is int
                        ? SubjectLabel(label, _subjectLabels[value]?.subject)
                        : Text(label),
                    trailing: value == current
                        ? Icon(
                            Icons.check_circle_rounded,
                            color: Theme.of(sheetContext).colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.pop(sheetContext, value),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  String _categoryName(String name) => _t('category_$name');
  static const _categories = <String>[
    'regular',
    'sport',
    'religion',
    'differentiation',
  ];

  Future<void> _editSubject([JStudiosSubject? original]) =>
      WorkspaceEditScope.run(context, () => _editSubjectImpl(original));

  Future<void> _editSubjectImpl([JStudiosSubject? original]) async {
    final terms = {if (original == null) _semester else ...original.semesters};
    var name = original?.name ?? '';
    var category = original?.category ?? 'regular';
    var teacher = original == null
        ? ''
        : _subjectDefaults[original.id]?.teacher ?? '';
    var room = original == null
        ? ''
        : _subjectDefaults[original.id]?.room ?? '';
    var subjectShort = original == null
        ? ''
        : _subjectLabels[original.id]?.subject ?? '';
    var teacherShort = original == null
        ? ''
        : _subjectLabels[original.id]?.teacher ?? '';
    var subjectColor = original == null
        ? 0xFF86A9EF
        : _subjectColors[original.id] ?? 0xFF86A9EF;
    final result =
        await showDialog<(String, String, String, String, int, String, String)>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, update) => AlertDialog(
              title: Text(
                original == null ? _t('addSubject') : _t('editSubject'),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('v050-subject-name'),
                      initialValue: name,
                      autofocus: true,
                      maxLength: 80,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(labelText: _t('subjectName')),
                      onChanged: (value) => name = value,
                    ),
                    Text(_t('semester')),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final term in JStudiosSubject.terms)
                          FilterChip(
                            label: Text(term),
                            selected: terms.isEmpty || terms.contains(term),
                            onSelected: (selected) => update(() {
                              if (terms.isEmpty) {
                                terms.addAll(JStudiosSubject.terms);
                              }
                              if (selected) {
                                terms.add(term);
                              } else {
                                terms.remove(term);
                              }
                              if (terms.length ==
                                  JStudiosSubject.terms.length) {
                                terms.clear();
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      key: const ValueKey('v075-rc2-subject-short'),
                      initialValue: subjectShort,
                      maxLength: 12,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: _t('subjectShort'),
                        helperText: _t('subjectShortHint'),
                      ),
                      onChanged: (value) => subjectShort = value,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const ValueKey('v051-subject-category'),
                      onPressed: () async {
                        final selection = await _choose<String>(
                          title: _t('category'),
                          options: [
                            for (final item in _categories)
                              (item, _categoryName(item)),
                          ],
                          current: category,
                        );
                        if (selection != null && dialogContext.mounted) {
                          update(() => category = selection);
                        }
                      },
                      icon: const Icon(Icons.category_outlined),
                      label: Text(
                        '${_t('category')}: ${_categoryName(category)}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('v075-subject-teacher'),
                      initialValue: teacher,
                      maxLength: 80,
                      decoration: InputDecoration(
                        labelText: _t('defaultTeacher'),
                      ),
                      onChanged: (value) => teacher = value,
                    ),
                    TextFormField(
                      key: const ValueKey('v075-rc2-teacher-short'),
                      initialValue: teacherShort,
                      maxLength: 12,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: _t('teacherShort'),
                        helperText: _t('teacherShortHint'),
                      ),
                      onChanged: (value) => teacherShort = value,
                    ),
                    TextFormField(
                      key: const ValueKey('v075-subject-room'),
                      initialValue: room,
                      maxLength: 60,
                      decoration: InputDecoration(labelText: _t('defaultRoom')),
                      onChanged: (value) => room = value,
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('v075-subject-color'),
                      onPressed: () async {
                        final chosen =
                            await JStudiosV073ColorSettings.showColorPicker(
                              dialogContext,
                              current: Color(subjectColor),
                              language: widget.settings.effectiveLanguage,
                            );
                        if (chosen != null && dialogContext.mounted) {
                          update(() => subjectColor = chosen.toARGB32());
                        }
                      },
                      icon: CircleAvatar(
                        radius: 10,
                        backgroundColor: Color(subjectColor),
                      ),
                      label: Text(_t('chooseSubjectColor')),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _t('averageExclusionHint'),
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(_t('cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, (
                    name.trim(),
                    category,
                    teacher.trim(),
                    room.trim(),
                    subjectColor,
                    subjectShort.trim(),
                    teacherShort.trim(),
                  )),
                  child: Text(_t('save')),
                ),
              ],
            ),
          ),
        );
    if (result == null || result.$1.isEmpty || !mounted) return;
    await _perform(() async {
      late final int subjectId;
      if (original == null) {
        subjectId = await _repository!.addSubject(
          result.$1,
          category: result.$2,
          semesters: terms,
        );
      } else {
        subjectId = original.id;
        await _repository!.updateSubject(
          original.id,
          name: result.$1,
          category: result.$2,
          semesters: terms,
        );
      }
      final store = JStudiosV070Store(_repository!);
      await store.saveSubjectDefaults(
        subjectId,
        teacher: result.$3,
        room: result.$4,
      );
      await store.setSubjectColor(subjectId, result.$5);
      await store.saveSubjectLabels(
        subjectId,
        subject: result.$6,
        teacher: result.$7,
      );
    });
  }

  Future<void> _addSubject() => _editSubject();

  Future<void> _addGrade() => _editGradeEntry();

  Future<void> _editGradeEntry([JStudiosGrade? original]) =>
      WorkspaceEditScope.run(context, () => _editGradeEntryImpl(original));

  Future<void> _editGradeEntryImpl([JStudiosGrade? original]) async {
    final choices = _subjects.where(
      (s) =>
          s.availableIn(original?.semester ?? _semester) ||
          s.id == original?.subjectId,
    );
    if (choices.isEmpty) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(_t('addSubjectFirst'))));
      return;
    }
    var subjectId =
        original?.subjectId ??
        (choices.any((s) => s.id == _selectedSubjectId)
            ? _selectedSubjectId!
            : choices.first.id);
    var kind = original?.kind ?? 'written';
    var gradeInput = original == null
        ? ''
        : original.value.toStringAsFixed(1).replaceAll('.', ',');
    var percentInput = '';
    DateTime? performedOn = DateTime.tryParse(original?.performedOn ?? '');
    var note = original?.note ?? '';
    final grade = await showDialog<(int, int, String, DateTime?, String)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => AlertDialog(
          title: Text(
            original == null
                ? _t('addGrade')
                : widget.settings.effectiveLanguage == 'de'
                ? 'Note bearbeiten'
                : 'Edit grade',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('v050-grade-subject'),
                  onPressed: () async {
                    final chosen = await _choose<int>(
                      title: _t('subject'),
                      current: subjectId,
                      options: [
                        for (final subject in choices)
                          (subject.id, subject.name),
                      ],
                    );
                    if (chosen != null && dialogContext.mounted) {
                      update(() => subjectId = chosen);
                    }
                  },
                  icon: const Icon(Icons.school_outlined),
                  label: SubjectLabel(
                    _subjects
                        .firstWhere((subject) => subject.id == subjectId)
                        .name,
                    _subjectLabels[subjectId]?.subject,
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('v051-grade-kind'),
                  onPressed: () async {
                    final chosen = await _choose<String>(
                      title: _t('kind'),
                      current: kind,
                      options: [
                        ('written', _t('written')),
                        ('other', _t('other')),
                        ('oral', _t('oral')),
                      ],
                    );
                    if (chosen != null && dialogContext.mounted) {
                      update(() => kind = chosen);
                    }
                  },
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(_t(kind)),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('v050-grade-value'),
                  initialValue: gradeInput,
                  keyboardType: TextInputType.text,
                  decoration: InputDecoration(
                    labelText: _t('grade'),
                    hintText: '2+ · 2,3 · 3-',
                  ),
                  onChanged: (value) => gradeInput = value,
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('v051-grade-percent'),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t('percentOptional'),
                    hintText: '0 – 100 %',
                  ),
                  onChanged: (value) => percentInput = value,
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('v060-grade-date'),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: dialogContext,
                      initialDate: performedOn ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null && dialogContext.mounted) {
                      update(() => performedOn = picked);
                    }
                  },
                  icon: const Icon(Icons.event_outlined),
                  label: Text(
                    performedOn == null
                        ? (widget.settings.effectiveLanguage == 'de'
                              ? 'Datum wählen (optional)'
                              : 'Choose date (optional)')
                        : '${performedOn!.day.toString().padLeft(2, '0')}.${performedOn!.month.toString().padLeft(2, '0')}.${performedOn!.year}',
                  ),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  key: const ValueKey('v060-grade-note'),
                  initialValue: note,
                  maxLength: 500,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: widget.settings.effectiveLanguage == 'de'
                        ? 'Notiz (optional)'
                        : 'Note (optional)',
                  ),
                  onChanged: (value) => note = value,
                ),
                const SizedBox(height: 8),
                Text(
                  _t('gradePriorityHint'),
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_t('cancel')),
            ),
            FilledButton(
              onPressed: () {
                final tenths = _parseGradeInput(gradeInput, percentInput);
                if (tenths == null) {
                  ScaffoldMessenger.maybeOf(dialogContext)
                      ?.showSnackBar(SnackBar(content: Text(_t('gradeHint'))));
                  return;
                }
                Navigator.pop(dialogContext, (
                  subjectId,
                  tenths,
                  kind,
                  performedOn,
                  note,
                ));
              },
              child: Text(_t('save')),
            ),
          ],
        ),
      ),
    );
    if (grade == null || !mounted) return;
    await _perform(() async {
      if (original == null) {
        await _repository!.addGrade(
          subjectId: grade.$1,
          gradeTenths: grade.$2,
          kind: grade.$3,
          weight: 1,
          semester: _semester,
          performedOn: grade.$4,
          note: grade.$5,
        );
      } else {
        await _repository!.updateGrade(
          id: original.id,
          subjectId: grade.$1,
          gradeTenths: grade.$2,
          kind: grade.$3,
          semester: original.semester,
          performedOn: grade.$4,
          note: grade.$5,
        );
      }
    });
  }

  static int? _parseGradeInput(String grade, String percent) {
    if (grade.trim().isNotEmpty) {
      return JStudiosGradeNotation.parseTenths(grade);
    }
    final value = int.tryParse(percent.trim());
    if (value == null || value < 0 || value > 100) return null;
    return GradeCalculator.fromPercent(value);
  }

  Future<void> _setReportGrade(JStudiosSubject subject) =>
      WorkspaceEditScope.run(context, () => _setReportGradeImpl(subject));

  Future<void> _setReportGradeImpl(JStudiosSubject subject) async {
    final current = _official(subject.id);
    final result = await JStudiosV075ReportGradePicker.show(
      context,
      subject: subject.name,
      semester: _semester,
      gradeLabel: _t('officialGrade'),
      cancelLabel: _t('cancel'),
      current: current?.grade,
    );
    if (result == null || !mounted) return;
    await _perform(
      () => _repository!.setReportGrade(
        subjectId: subject.id,
        semester: _semester,
        grade: result,
      ),
    );
  }

  Future<bool?> _confirm(String message) => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(_t('delete')),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(_t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(_t('delete')),
        ),
      ],
    ),
  );

  Future<void> _deleteSubject(JStudiosSubject subject) =>
      WorkspaceEditScope.run(context, () => _deleteSubjectImpl(subject));

  Future<void> _deleteSubjectImpl(JStudiosSubject subject) async {
    if (await _confirm(_t('deleteSubjectWarning')) != true || !mounted) return;
    await _perform(() => _repository!.deleteSubject(subject.id));
  }

  Future<void> _deleteGrade(JStudiosGrade grade) =>
      WorkspaceEditScope.run(context, () => _deleteGradeImpl(grade));

  Future<void> _deleteGradeImpl(JStudiosGrade grade) async {
    if (await _confirm(_t('deleteGradeWarning')) != true || !mounted) return;
    await _perform(() => _repository!.deleteGrade(grade.id));
  }

  Future<void> _deleteReportGrade(JStudiosSubject subject) =>
      WorkspaceEditScope.run(context, () => _deleteReportGradeImpl(subject));

  Future<void> _deleteReportGradeImpl(JStudiosSubject subject) async {
    if (await _confirm(_t('deleteReportWarning')) != true || !mounted) return;
    await _perform(
      () => _repository!.deleteReportGrade(
        subjectId: subject.id,
        semester: _semester,
      ),
    );
  }

  JStudiosReportGrade? _official(int id) {
    for (final entry in _reportGrades) {
      if (entry.subjectId == id && entry.semester == _semester) return entry;
    }
    return null;
  }

  List<JStudiosGrade> _gradesFor(int id) => _grades
      .where((grade) => grade.subjectId == id && grade.semester == _semester)
      .toList(growable: false);

  double? _forecast(int subjectId) =>
      GradeCalculator.provisionalAverage(_gradesFor(subjectId));

  String _format(double? number) =>
      number == null ? '–' : number.toStringAsFixed(2).replaceAll('.', ',');

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SelectableText('${_t('error')}: $_error'),
        ),
      );
    }
    return JStudiosV047AdaptivePanes(
      oled: widget.settings.themeMode == AppThemeMode.oled,
      fallback: _normalLayout(context),
      information: _flexInformation(context),
      controls: _flexControls(context),
    );
  }

  String get _title => switch (widget.index) {
    1 => widget.texts('grades'),
    3 => widget.texts('report'),
    _ => widget.texts('subjects'),
  };

  Widget _normalLayout(BuildContext context) => HeaderViewport(
    builder: (top) => ListView(
      key: const ValueKey('v050-normal-list'),
      padding: EdgeInsets.fromLTRB(20, top + 18, 20, 108),
      children: [
        Text(_title, style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 6),
        Text(
          '${_t('semester')}: $_semester',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (widget.index != 4) ...[
          const SizedBox(height: 20),
          _summary(context),
        ],
        const SizedBox(height: 16),
        _controls(context),
      ],
    ),
  );

  Widget _flexInformation(BuildContext context) => Column(
    key: const ValueKey('v050-flex-information'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(_title, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 12),
      if (widget.index != 4) ...[
        _summary(context),
        const SizedBox(height: 12),
      ] else
        Text(
          '${_subjects.length} ${_t('subjects')}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      if (widget.index != 4)
        Text(
          _t('forecastIsNotOfficial'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ],
  );

  Widget _flexControls(BuildContext context) => Column(
    key: const ValueKey('v050-flex-controls'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(_t('input'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      _controls(context),
    ],
  );

  Widget _summary(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final report = _reportGrades.where((g) => g.semester == _semester);
    final currentGrades = _grades.where((g) => g.semester == _semester);
    if (widget.index == 4) {
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _metric(
            colors,
            Icons.menu_book_rounded,
            _t('subjects'),
            '${_subjects.length}',
          ),
        ],
      );
    }
    if (widget.index == 3) {
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _metric(
            colors,
            Icons.verified_rounded,
            _t('officialAverage'),
            _format(GradeCalculator.officialAverage(_subjects, report)),
          ),
          _metric(
            colors,
            Icons.assignment_turned_in_outlined,
            _t('officialRecorded'),
            '${report.length}',
          ),
        ],
      );
    }
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _metric(
          colors,
          Icons.school_rounded,
          _t('grades'),
          '${currentGrades.length}',
        ),
        _metric(
          colors,
          Icons.info_outline_rounded,
          _t('provisional'),
          _format(GradeCalculator.provisionalAverage(currentGrades)),
        ),
      ],
    );
  }

  Widget _metric(
    ColorScheme colors,
    IconData icon,
    String label,
    String value,
  ) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: colors.primary.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: colors.primary),
        const SizedBox(height: 6),
        Text(
          value,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    ),
  );

  Widget _controls(BuildContext context) => switch (widget.index) {
    4 => _subjectControls(context),
    3 => _reportControls(context),
    _ => _gradeControls(context),
  };

  Widget _subjectControls(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Chip(
            avatar: const Icon(Icons.menu_book_outlined, size: 18),
            label: Text('${_subjects.length} ${_t('subjects')}'),
          ),
          FilledButton.icon(
            key: const ValueKey('v050-add-subject'),
            onPressed: _addSubject,
            icon: const Icon(Icons.add_rounded),
            label: Text(_t('addSubject')),
          ),
        ],
      ),
      const SizedBox(height: 10),
      if (_subjects.isEmpty)
        Text(_t('noSubjects'))
      else
        LayoutBuilder(
          builder: (context, limits) {
            final twoColumns = limits.maxWidth >= 820;
            final cardWidth = twoColumns
                ? (limits.maxWidth - 12) / 2
                : limits.maxWidth;
            return Wrap(
              key: const ValueKey('v050-subject-list'),
              spacing: 12,
              runSpacing: 0,
              children: [
                for (final subject in _subjects)
                  SizedBox(
                    width: cardWidth,
                    child: _subjectTile(context, subject),
                  ),
              ],
            );
          },
        ),
    ],
  );

  Future<void> _editSubjectColor(JStudiosSubject subject) =>
      WorkspaceEditScope.run(context, () => _editSubjectColorImpl(subject));

  Future<void> _editSubjectColorImpl(JStudiosSubject subject) async {
    final choices = <int>[
      // Klassische kräftige Hefterfarben
      0xFF005A35, 0xFF178647, 0xFFB22132, 0xFFEF3034,
      0xFF1D4EA9, 0xFF007FC3, 0xFF592995, 0xFFF2A100,
      0xFFE9CC35, 0xFF56342B, 0xFF333944, 0xFFEEEEEE,
      // Zusätzlich weichere und moderne Farbabstufungen
      0xFF86A9EF, 0xFF5FBFAE, 0xFFF1A979, 0xFFB59AF6,
      0xFFEB82B0, 0xFFF0D277, 0xFF6CBDE8, 0xFFB6C275,
      0xFF4F6993, 0xFF537A5F, 0xFF8C3857, 0xFF548384,
    ];
    final picked = await showSkolaryFloatingSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(subject.name, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final argb in choices)
                        InkWell(
                          onTap: () => Navigator.of(ctx).pop(argb),
                          borderRadius: BorderRadius.circular(24),
                          child: CircleAvatar(
                            radius: 22,
                            backgroundColor: Color(argb),
                            child: _subjectColors[subject.id] == argb
                                ? const Icon(
                                    Icons.check_rounded,
                                    color: Colors.black,
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.colorize_outlined),
                label: Text(_t('customColor')),
                onPressed: () async {
                  final custom =
                      await JStudiosV073ColorSettings.showColorPicker(
                        ctx,
                        language: widget.settings.effectiveLanguage,
                        current: Color(
                          _subjectColors[subject.id] ?? 0xFF86A9EF,
                        ),
                      );
                  if (custom != null && ctx.mounted) {
                    Navigator.of(ctx).pop(custom.toARGB32());
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || _repository == null || !mounted) {
      return;
    }
    try {
      await JStudiosV070Store(_repository!).setSubjectColor(subject.id, picked);
      await _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Widget _subjectTile(BuildContext context, JStudiosSubject subject) {
    final accent = Color(_subjectColors[subject.id] ?? 0xFF86A9EF);

    // A Material IconButton uses a 48 dp touch target. The two-column action
    // cluster therefore needs 96 dp, regardless of its smaller icon size.
    Widget action(IconData icon, String tooltip, VoidCallback onTap) =>
        SizedBox(
          width: 48,
          height: 48,
          child: IconButton(
            tooltip: tooltip,
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            padding: EdgeInsets.zero,
            iconSize: 20,
            onPressed: onTap,
            icon: Icon(icon),
          ),
        );

    final actionGrid = SizedBox(
      width: 96,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              action(
                Icons.palette_outlined,
                JStudiosV070Strings.text(
                  widget.settings.effectiveLanguage,
                  'subjectColor',
                ),
                () => _editSubjectColor(subject),
              ),
              action(
                Icons.edit_outlined,
                _t('editSubject'),
                () => _editSubject(subject),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              action(
                Icons.delete_outline_rounded,
                _t('delete'),
                () => _deleteSubject(subject),
              ),
              const SizedBox(width: 48, height: 48),
            ],
          ),
        ],
      ),
    );

    final subjectInfo = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SubjectLabel(
          subject.name,
          _subjectLabels[subject.id]?.subject,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 3),
        Text(
          _categoryName(subject.category),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if ((_subjectDefaults[subject.id]?.teacher ?? '').isNotEmpty ||
            (_subjectDefaults[subject.id]?.room ?? '').isNotEmpty)
          Text(
            [
              _subjectDefaults[subject.id]?.teacher ?? '',
              _subjectDefaults[subject.id]?.room ?? '',
            ].where((part) => part.isNotEmpty).join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          ),
      ],
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // In narrow Fold/tabletop panes give subject names the full row.
            // On wider panes, keep the 2x2 action cluster on the right.
            if (constraints.maxWidth < 290) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CircleAvatar(radius: 11, backgroundColor: accent),
                      const SizedBox(width: 12),
                      Expanded(child: subjectInfo),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Align(alignment: Alignment.centerRight, child: actionGrid),
                ],
              );
            }
            return Row(
              children: [
                CircleAvatar(radius: 11, backgroundColor: accent),
                const SizedBox(width: 12),
                Expanded(child: subjectInfo),
                const SizedBox(width: 8),
                actionGrid,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _gradeControls(BuildContext context) {
    final visible = _grades
        .where(
          (g) =>
              g.semester == _semester &&
              (_selectedSubjectId == null || g.subjectId == _selectedSubjectId),
        )
        .toList(growable: false);
    final legacy = _grades.where((g) => g.semester == 'unassigned');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const ValueKey('v050-add-grade'),
            onPressed: _addGrade,
            icon: const Icon(Icons.add_chart_rounded),
            label: Text(_t('addGrade')),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('v051-grade-filter'),
          onPressed: () async {
            final chosen = await _choose<int>(
              title: _t('filter'),
              current: _selectedSubjectId ?? -1,
              options: [
                (-1, _t('allSubjects')),
                for (final s in _subjects)
                  if (s.availableIn(_semester) ||
                      _grades.any(
                        (g) => g.semester == _semester && g.subjectId == s.id,
                      ))
                    (s.id, s.name),
              ],
            );
            if (chosen != null && mounted) {
              setState(() => _selectedSubjectId = chosen < 0 ? null : chosen);
            }
          },
          icon: const Icon(Icons.filter_alt_outlined),
          label: SubjectLabel(
            _selectedSubjectId == null
                ? _t('allSubjects')
                : _subjects.firstWhere((s) => s.id == _selectedSubjectId).name,
            _subjectLabels[_selectedSubjectId]?.subject,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _t('forecastIsNotOfficial'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (visible.isEmpty)
          Text(_t('noGrades'))
        else
          for (final grade in visible) _gradeTile(grade),
        if (legacy.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            _t('unassignedLegacy'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            _t('legacyDisclaimer'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          for (final grade in legacy) _gradeTile(grade),
        ],
      ],
    );
  }

  Widget _gradeTile(JStudiosGrade grade) {
    final subjectName = _subjects
        .where((subject) => subject.id == grade.subjectId)
        .map((subject) => subject.name)
        .firstOrNull;
    final details = <String>[_t(grade.kind), grade.semester];
    if (grade.performedOn.isNotEmpty) details.add(grade.performedOn);
    if (grade.note.isNotEmpty) details.add(grade.note);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      child: ListTile(
        key: ValueKey('v050-grade-${grade.id}'),
        leading: CircleAvatar(
          backgroundColor: Color(_subjectColors[grade.subjectId] ?? 0xFF86A9EF),
          foregroundColor: Colors.black,
          child: Text(JStudiosV074GradeNotation.label(grade.value)),
        ),
        title: SubjectLabel(
          subjectName ?? _t('subject'),
          _subjectLabels[grade.subjectId]?.subject,
        ),
        subtitle: Text(details.join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: ValueKey('v060-grade-edit-${grade.id}'),
              tooltip: widget.settings.effectiveLanguage == 'de'
                  ? 'Bearbeiten'
                  : 'Edit',
              onPressed: () => _editGradeEntry(grade),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: _t('delete'),
              onPressed: () => _deleteGrade(grade),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reportControls(BuildContext context) {
    final current = _reportGrades.where((g) => g.semester == _semester);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "${_t('officialOnlyHint')}\n${_t('reportLegend')}",
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 14),
        if (_subjects.isEmpty)
          Text(_t('addSubjectFirst'))
        else
          for (final subject in _subjects)
            if (subject.availableIn(_semester) ||
                current.any((r) => r.subjectId == subject.id))
              _reportSubjectTile(subject),
        if (current.isEmpty) ...[
          const SizedBox(height: 12),
          Text(_t('noOfficialGrades')),
        ],
      ],
    );
  }

  Widget _reportSubjectTile(JStudiosSubject subject) {
    final official = _official(subject.id);
    final forecast = _forecast(subject.id);
    final details = [
      'Ø ${_format(forecast)}',
      if (!subject.countsForReportAverage) _t('excluded'),
    ].join(' · ');
    final edit = Tooltip(
      message: _t('officialGrade'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Icon(
          Icons.edit_note_rounded,
          key: ValueKey('v051-report-edit-${subject.id}'),
        ),
      ),
    );
    final remove = official == null
        ? null
        : IconButton(
            tooltip: _t('delete'),
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => _deleteReportGrade(subject),
          );
    return Card(
      margin: const EdgeInsets.only(bottom: 7),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: InkWell(
        key: ValueKey('report-row-${subject.id}'),
        borderRadius: BorderRadius.circular(22),
        onTap: () => _setReportGrade(subject),
        child: LayoutBuilder(
          builder: (context, size) {
            // Material ListTile reserves at least 56dp for leading and 48dp
            // for EACH action; on a Fold pane this leaves no width for text.
            if (size.maxWidth < 360) {
              return Padding(
                key: ValueKey('v075-rc5-compact-report-${subject.id}'),
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          child: Text(official?.grade.toString() ?? '–'),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            subject.name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(details, style: Theme.of(context).textTheme.bodySmall),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [edit, ?remove],
                    ),
                  ],
                ),
              );
            }
            return ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              title: Text(subject.name),
              subtitle: Text(details),
              leading: CircleAvatar(
                child: Text(official?.grade.toString() ?? '–'),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [edit, ?remove],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _V051Strings {
  static const _strings = <String, Map<String, String>>{
    'de': {
      'subjectShort': "Fachkürzel (optional)",
      'subjectShortHint': "Kompakte Wochenansicht, z. B. BWR",
      'defaultTeacher': "Lehrkraft (Standard)",
      'teacherShort': "Lehrerkürzel (optional)",
      'teacherShortHint': "z. B. SCHM",
      'defaultRoom': "Raum (Standard)",
      'chooseSubjectColor': "Fachfarbe auswählen",
      'customColor': "Eigene Farbe auswählen (HEX / HSV)",
      'subjects': 'Fächer',
      'grades': 'Noten',
      'average': 'Durchschnitt',
      'addSubject': 'Fach hinzufügen',
      'addGrade': 'Note hinzufügen',
      'subject': 'Fach',
      'subjectName': 'Fachname',
      'grade': 'Note',
      'gradeHint': 'Z. B. 2+, 2,3 oder 3- eingeben.',
      'kind': 'Leistungsart',
      'written': 'Schriftlich',
      'oral': 'Mündliche Mitarbeit (Teilleistung)',
      'other': 'Sonstige Leistungsnote',
      'weight': 'Gewichtung',
      'filter': 'Fach filtern',
      'allSubjects': 'Alle Fächer',
      'save': 'Speichern',
      'cancel': 'Abbrechen',
      'delete': 'Löschen',
      'noSubjects': 'Noch keine Fächer angelegt.',
      'noGrades': 'Noch keine Noten erfasst.',
      'offlineNotice': 'Nur lokal auf diesem Gerät gespeichert · Noch keine Synchronisierung',
      'input': 'Eingabe und Verwaltung',
      'error': 'Fehler',
      'deleteSubjectWarning':
          'Dieses Fach und alle zugehörigen Noten endgültig löschen?',
      'deleteGradeWarning': 'Diese Note endgültig löschen?',
    },
    'en': {
      'subjectShort': "Subject abbreviation (optional)",
      'subjectShortHint': "Compact week view, e.g. MATH",
      'defaultTeacher': "Teacher (default)",
      'teacherShort': "Teacher abbreviation (optional)",
      'teacherShortHint': "e.g. SMTH",
      'defaultRoom': "Room (default)",
      'chooseSubjectColor': "Choose subject color",
      'customColor': "Choose custom color (HEX / HSV)",
      'subjects': 'Subjects',
      'grades': 'Grades',
      'average': 'Average',
      'addSubject': 'Add subject',
      'addGrade': 'Add grade',
      'subject': 'Subject',
      'subjectName': 'Subject name',
      'grade': 'Grade',
      'gradeHint': 'Enter e.g. 2+, 2.3 or 3-.',
      'kind': 'Assessment type',
      'written': 'Written',
      'oral': 'Oral participation (component)',
      'other': 'Other performance grade',
      'weight': 'Weight',
      'filter': 'Filter subject',
      'allSubjects': 'All subjects',
      'save': 'Save',
      'cancel': 'Cancel',
      'delete': 'Delete',
      'noSubjects': 'No subjects yet.',
      'noGrades': 'No grades yet.',
      'offlineNotice': 'Stored locally on this device · Sync not available yet',
      'input': 'Input and management',
      'error': 'Error',
      'deleteSubjectWarning':
          'Permanently delete this subject and all its grades?',
      'deleteGradeWarning': 'Permanently delete this grade?',
    },
    'lb': {
      'subjectShort': "Fachkierzel (optional)",
      'subjectShortHint': "Kompakt Wochenusiicht, z. B. BWR",
      'defaultTeacher': "Enseignant (Standard)",
      'teacherShort': "Enseignantskierzel (optional)",
      'teacherShortHint': "z. B. SCHM",
      'defaultRoom': "Sall (Standard)",
      'chooseSubjectColor': "Fachfaarf auswielen",
      'customColor': "Eege Faarf auswielen (HEX / HSV)",
      'subjects': 'Fächer',
      'grades': 'Notten',
      'average': 'Duerchschnëtt',
      'addSubject': 'Fach derbäisetzen',
      'addGrade': 'Nott derbäisetzen',
      'subject': 'Fach',
      'subjectName': 'Numm vum Fach',
      'grade': 'Nott',
      'gradeHint': 'Zum Beispill 2+, 2,3 oder 3- aginn.',
      'kind': 'Aart vun der Leeschtung',
      'written': 'Schrëftlech',
      'oral': 'Mëndlech Mataarbecht (Deelleeschtung)',
      'other': 'Aner Leeschtungsnott',
      'weight': 'Gewiichtung',
      'filter': 'Fach filteren',
      'allSubjects': 'All Fächer',
      'save': 'Späicheren',
      'cancel': 'Ofbriechen',
      'delete': 'Läschen',
      'noSubjects': 'Nach keng Fächer.',
      'noGrades': 'Nach keng Notten.',
      'offlineNotice':
          'Nëmme lokal um Apparat gespäichert · Nach keng Synchronisatioun',
      'input': 'Aginn a verwalten',
      'error': 'Feeler',
      'deleteSubjectWarning': 'Dëst Fach an all seng Notten definitiv läschen?',
      'deleteGradeWarning': 'Dës Nott definitiv läschen?',
    },
    'ru': {
      'subjectShort': "Сокращение предмета (необязательно)",
      'subjectShortHint': "Компактный вид недели, напр. МАТ",
      'defaultTeacher': "Учитель (по умолчанию)",
      'teacherShort': "Сокращение имени учителя (необязательно)",
      'teacherShortHint': "напр. ИВАН",
      'defaultRoom': "Кабинет (по умолчанию)",
      'chooseSubjectColor': "Выбрать цвет предмета",
      'customColor': "Выбрать свой цвет (HEX / HSV)",
      'subjects': 'Предметы',
      'grades': 'Оценки',
      'average': 'Средний балл',
      'addSubject': 'Добавить предмет',
      'addGrade': 'Добавить оценку',
      'subject': 'Предмет',
      'subjectName': 'Название предмета',
      'grade': 'Оценка',
      'gradeHint': 'Введи, например, 2+, 2,3 или 3-.',
      'kind': 'Тип работы',
      'written': 'Письменная',
      'oral': 'Устная работа на уроке (часть оценки)',
      'other': 'Другая оценка за работу',
      'weight': 'Вес',
      'filter': 'Фильтр по предмету',
      'allSubjects': 'Все предметы',
      'save': 'Сохранить',
      'cancel': 'Отмена',
      'delete': 'Удалить',
      'noSubjects': 'Пока нет предметов.',
      'noGrades': 'Пока нет оценок.',
      'offlineNotice': 'Локально на устройстве · Синхронизация пока недоступна',
      'input': 'Ввод и управление',
      'error': 'Ошибка',
      'deleteSubjectWarning': 'Удалить предмет вместе со всеми оценками?',
      'deleteGradeWarning': 'Удалить эту оценку?',
    },
    'pl': {
      'subjectShort': "Skrót przedmiotu (opcjonalnie)",
      'subjectShortHint': "Kompaktowy widok tygodnia, np. MAT",
      'defaultTeacher': "Nauczyciel (domyślny)",
      'teacherShort': "Skrót nazwiska nauczyciela (opcjonalnie)",
      'teacherShortHint': "np. KOW",
      'defaultRoom': "Sala (domyślna)",
      'chooseSubjectColor': "Wybierz kolor przedmiotu",
      'customColor': "Wybierz własny kolor (HEX / HSV)",
      'subjects': 'Przedmioty',
      'grades': 'Oceny',
      'average': 'Średnia',
      'addSubject': 'Dodaj przedmiot',
      'addGrade': 'Dodaj ocenę',
      'subject': 'Przedmiot',
      'subjectName': 'Nazwa przedmiotu',
      'grade': 'Ocena',
      'gradeHint': 'Wpisz np. 2+, 2,3 lub 3-.',
      'kind': 'Rodzaj pracy ocenianej',
      'written': 'Pisemna',
      'oral': 'Aktywność ustna (składnik oceny)',
      'other': 'Inna ocena cząstkowa',
      'weight': 'Waga',
      'filter': 'Filtruj przedmiot',
      'allSubjects': 'Wszystkie przedmioty',
      'save': 'Zapisz',
      'cancel': 'Anuluj',
      'delete': 'Usuń',
      'noSubjects': 'Brak przedmiotów.',
      'noGrades': 'Brak ocen.',
      'offlineNotice': 'Zapisane lokalnie na urządzeniu · Brak synchronizacji',
      'input': 'Wprowadzanie i zarządzanie',
      'error': 'Błąd',
      'deleteSubjectWarning':
          'Trwale usunąć ten przedmiot i wszystkie powiązane oceny?',
      'deleteGradeWarning': 'Trwale usunąć tę ocenę?',
    },
    'tr': {
      'subjectShort': "Ders kısaltması (isteğe bağlı)",
      'subjectShortHint': "Kompakt hafta görünümü, örn. MAT",
      'defaultTeacher': "Öğretmen (varsayılan)",
      'teacherShort': "Öğretmen kısaltması (isteğe bağlı)",
      'teacherShortHint': "örn. YLMZ",
      'defaultRoom': "Derslik (varsayılan)",
      'chooseSubjectColor': "Ders rengini seç",
      'customColor': "Özel renk seç (HEX / HSV)",
      'subjects': 'Dersler',
      'grades': 'Notlar',
      'average': 'Ortalama',
      'addSubject': 'Ders ekle',
      'addGrade': 'Not ekle',
      'subject': 'Ders',
      'subjectName': 'Ders adı',
      'grade': 'Not',
      'gradeHint': 'Örneğin 2+, 2,3 veya 3- gir.',
      'kind': 'Değerlendirme türü',
      'written': 'Yazılı',
      'oral': 'Sözlü katılım (bileşen)',
      'other': 'Diğer değerlendirme notu',
      'weight': 'Ağırlık',
      'filter': 'Ders filtrele',
      'allSubjects': 'Tüm dersler',
      'save': 'Kaydet',
      'cancel': 'İptal',
      'delete': 'Sil',
      'noSubjects': 'Henüz ders yok.',
      'noGrades': 'Henüz not yok.',
      'offlineNotice': 'Yalnızca bu cihazda kayıtlı · Eşitleme henüz yok',
      'input': 'Giriş ve yönetim',
      'error': 'Hata',
      'deleteSubjectWarning':
          'Bu ders ve tüm notları kalıcı olarak silinsin mi?',
      'deleteGradeWarning': 'Bu not kalıcı olarak silinsin mi?',
    },
    'uk': {
      'subjectShort': "Скорочення предмета (необов’язково)",
      'subjectShortHint': "Компактний вигляд тижня, напр. МАТ",
      'defaultTeacher': "Учитель (типово)",
      'teacherShort': "Скорочення імені вчителя (необов’язково)",
      'teacherShortHint': "напр. ІВАН",
      'defaultRoom': "Кабінет (типово)",
      'chooseSubjectColor': "Вибрати колір предмета",
      'customColor': "Вибрати власний колір (HEX / HSV)",
      'subjects': 'Предмети',
      'grades': 'Оцінки',
      'average': 'Середній бал',
      'addSubject': 'Додати предмет',
      'addGrade': 'Додати оцінку',
      'subject': 'Предмет',
      'subjectName': 'Назва предмета',
      'grade': 'Оцінка',
      'gradeHint': 'Наприклад, 2+, 2,3 або 3-.',
      'kind': 'Тип роботи',
      'written': 'Письмова',
      'oral': 'Усна участь (складова)',
      'other': 'Інша підсумкова оцінка',
      'weight': 'Вага',
      'filter': 'Фільтр за предметом',
      'allSubjects': 'Усі предмети',
      'save': 'Зберегти',
      'cancel': 'Скасувати',
      'delete': 'Видалити',
      'noSubjects': 'Предметів ще немає.',
      'noGrades': 'Оцінок ще немає.',
      'offlineNotice': 'Лише на пристрої · Синхронізація поки недоступна',
      'input': 'Введення та керування',
      'error': 'Помилка',
      'deleteSubjectWarning': 'Видалити предмет і всі його оцінки?',
      'deleteGradeWarning': 'Видалити цю оцінку?',
    },
  };

  static const _extras = <String, Map<String, String>>{
    'de': {
      'editSubject': 'Fach bearbeiten',
      'category': 'Fachbereich',
      'category_regular': 'Reguläres Fach',
      'category_sport': 'Sport (nicht im Zeugnisdurchschnitt)',
      'category_religion': 'Religion (nicht im Zeugnisdurchschnitt)',
      'category_differentiation': 'Differenzierungsbereich (ausgenommen)',
      'averageExclusionHint': 'Sport, Religion und Differenzierungsbereich zählen laut Schulkonzept nicht zum Zeugnisdurchschnitt.',
      'addSubjectFirst': 'Bitte zuerst im Modul Fächer ein Fach anlegen.',
      'percentOptional': 'Prozentwert (optional)',
      'gradePriorityHint': 'Deine eingetragene Note zählt statt des Prozentwerts. Mündliche Mitarbeit ist eine Teilleistung.',
      'semester': 'Halbjahr',
      'provisional': 'Aktueller Notenschnitt',
      'forecastIsNotOfficial': 'Aus deinen eingetragenen Noten berechnet.',
      'officialAverage': 'Zeugnisdurchschnitt (bisher)',
      'officialRecorded': 'Zeugnisnoten erfasst',
      'officialGrade': 'Offizielle Zeugnisnote',
      'officialOnlyHint':
          'Hier zählen deine Zeugnisnoten. Einzelnoten bleiben gespeichert.',
      'noOfficialGrades': 'Noch keine offiziellen Zeugnisnoten erfasst.',
      'unassignedLegacy': 'Ältere Noten ohne Halbjahr',
      'legacyDisclaimer': 'Alteinträge aus v0.5.0 bleiben erhalten; das Halbjahr war damals nicht gespeichert. Frühere freie Gewichtungen gelten nicht für die neue schulische Prognose.',
      'reportLegend': 'Kreis: Zeugnisnote · Ø vorläufiger Schnitt',
      'excluded': 'Vom Zeugnisdurchschnitt ausgenommen',
      'deleteReportWarning':
          'Diese offizielle Zeugnisnote löschen? Einzelnoten bleiben erhalten.',
    },
    'en': {
      'editSubject': 'Edit subject',
      'category': 'Subject category',
      'category_regular': 'Regular subject',
      'category_sport': 'Sport (excluded from report average)',
      'category_religion': 'Religion (excluded from report average)',
      'category_differentiation': 'Differentiation (excluded)',
      'averageExclusionHint': 'Sport, religion and differentiation subjects are excluded from the official report average.',
      'addSubjectFirst': 'First add a subject in Subjects.',
      'percentOptional': 'Percentage (optional)',
      'gradePriorityHint': 'The entered grade takes priority over a percentage. Oral participation is one component.',
      'semester': 'Term',
      'provisional': 'Current grade average',
      'forecastIsNotOfficial': 'Based on your entered grades.',
      'officialAverage': 'Report average',
      'officialRecorded': 'Report grades entered',
      'officialGrade': 'Official report grade',
      'officialOnlyHint':
          'Your report grades count here. Individual grades remain saved.',
      'noOfficialGrades': 'No official report grades yet.',
      'unassignedLegacy': 'Legacy grades without term',
      'legacyDisclaimer': 'Old v0.5.0 entries are preserved without an assigned term. Previous arbitrary weights are not used for the new estimate.',
      'reportLegend': 'Circle: report grade · Ø provisional average',
      'excluded': 'Excluded from report average',
      'deleteReportWarning':
          'Delete this report grade? Individual grades will remain.',
    },
    'lb': {
      'editSubject': 'Fach änneren',
      'category': 'Fachberäich',
      'category_regular': 'Reguläert Fach',
      'category_sport': 'Sport (ausgeschloss)',
      'category_religion': 'Relioun (ausgeschloss)',
      'category_differentiation': 'Differenzéierungsberäich (ausgeschloss)',
      'averageExclusionHint': 'Sport, Relioun an Differenzéierungsberäich zielen laut Schoulkonzept net an den Zeegnesduerchschnëtt.',
      'addSubjectFirst': 'Füüg als éischt e Fach bei de Fächer derbäi.',
      'percentOptional': 'Prozent (optional)',
      'gradePriorityHint': 'Déi agedroen Nott huet Virrang virum Prozentsaz. Mëndlech Mataarbecht ass eng Deelleeschtung.',
      'semester': 'Hallefjoer',
      'provisional': 'Aktuellen Nottenduerchschnëtt',
      'forecastIsNotOfficial': 'Aus dengen agedroenen Notte berechent.',
      'officialAverage': 'Zeegnesduerchschnëtt (bis elo)',
      'officialRecorded': 'Zeegnesnotten agedroen',
      'officialGrade': 'Offiziell Zeegnesnott',
      'officialOnlyHint':
          'Hei zielen deng Zeegnesnotten. Eenzelnotte bleiwe gespäichert.',
      'noOfficialGrades': 'Nach keng offiziell Zeegnesnotten.',
      'unassignedLegacy': 'Al Notten ouni Hallefjoer',
      'legacyDisclaimer': 'Al Andräg aus v0.5.0 bleiwen erhalen; d\'Hallefjoer gouf deemools net gespäichert. Fréier fräi Gewiichter gëllen net fir déi nei schoulesch Prognos.',
      'reportLegend': 'Krees: Zeugnisnott · Ø provisoreschen Duerchschnëtt',
      'excluded': 'Net am Duerchschnëtt',
      'deleteReportWarning':
          'Dës offiziell Zeegnesnott läschen? Eenzelnotte bleiwen.',
    },
    'ru': {
      'editSubject': 'Изменить предмет',
      'category': 'Категория',
      'category_regular': 'Обычный предмет',
      'category_sport': 'Спорт (исключён)',
      'category_religion': 'Религия (исключена)',
      'category_differentiation': 'Предметы дифференциации (исключены)',
      'averageExclusionHint': 'Спорт, религия и предметы дифференциации не входят в средний балл по табелю согласно школьной концепции.',
      'addSubjectFirst': 'Сначала добавь предмет в разделе «Предметы».',
      'percentOptional': 'Процент (необязательно)',
      'gradePriorityHint': 'Введённая оценка важнее процента. Устная работа является частью оценки.',
      'semester': 'Полугодие',
      'provisional': 'Текущий средний балл',
      'forecastIsNotOfficial': 'Рассчитано по введённым оценкам.',
      'officialAverage': 'Средний балл по табелю (пока)',
      'officialRecorded': 'Внесено итоговых оценок',
      'officialGrade': 'Итоговая оценка',
      'officialOnlyHint':
          'Здесь учитываются итоговые оценки. Отдельные оценки сохраняются.',
      'noOfficialGrades': 'Итоговых оценок пока нет.',
      'unassignedLegacy': 'Старые оценки без полугодия',
      'legacyDisclaimer': 'Старые записи из версии v0.5.0 сохранены: полугодие тогда не записывалось. Прежние произвольные веса не используются в новом школьном прогнозе.',
      'reportLegend':
          'В круге — итоговая оценка · Ø предварительный средний балл',
      'excluded': 'Не учитывается',
      'deleteReportWarning':
          'Удалить эту итоговую оценку? Отдельные оценки останутся.',
    },
    'pl': {
      'editSubject': 'Edytuj przedmiot',
      'category': 'Kategoria',
      'category_regular': 'Przedmiot podstawowy',
      'category_sport': 'Sport (wykluczony)',
      'category_religion': 'Religia (wykluczona)',
      'category_differentiation': 'Zróżnicowanie (wykluczone)',
      'averageExclusionHint': 'Zgodnie z koncepcją szkoły sport, religia i zróżnicowanie nie są liczone do średniej świadectwa.',
      'addSubjectFirst': 'Najpierw dodaj przedmiot w module Przedmioty.',
      'percentOptional': 'Procent (opcjonalnie)',
      'gradePriorityHint': 'Wpisana ocena ma pierwszeństwo przed procentem. Aktywność ustna to część oceny.',
      'semester': 'Półrocze',
      'provisional': 'Aktualna średnia ocen',
      'forecastIsNotOfficial': 'Obliczono z wpisanych ocen.',
      'officialAverage': 'Średnia świadectwa (dotychczas)',
      'officialRecorded': 'Wpisane oceny na świadectwie',
      'officialGrade': 'Ocena na świadectwie',
      'officialOnlyHint': 'Tutaj liczą się oceny ze świadectwa. Poszczególne oceny pozostają zapisane.',
      'noOfficialGrades': 'Brak ocen na świadectwie.',
      'unassignedLegacy': 'Stare oceny bez półrocza',
      'legacyDisclaimer': 'Starsze wpisy z wersji v0.5.0 zostają zachowane; półrocze nie było wtedy zapisywane. Poprzednie dowolne wagi nie są uwzględniane w nowej prognozie szkolnej.',
      'reportLegend': 'W kółku ocena na świadectwie · Ø bieżąca średnia',
      'excluded': 'Wykluczony',
      'deleteReportWarning':
          'Usunąć tę ocenę na świadectwie? Oceny cząstkowe zostaną zachowane.',
    },
    'tr': {
      'editSubject': 'Dersi düzenle',
      'category': 'Kategori',
      'category_regular': 'Normal ders',
      'category_sport': 'Spor (hariç)',
      'category_religion': 'Din (hariç)',
      'category_differentiation': 'Seçmeli alan (hariç)',
      'averageExclusionHint': 'Okul konseptine göre spor, din ve seçmeli alan karne ortalamasına katılmaz.',
      'addSubjectFirst': 'Önce Dersler bölümünde ders ekle.',
      'percentOptional': 'Yüzde (isteğe bağlı)',
      'gradePriorityHint': 'Girilen not yüzdeden önceliklidir. Sözlü katılım değerlendirme bileşenidir.',
      'semester': 'Dönem',
      'provisional': 'Güncel not ortalaması',
      'forecastIsNotOfficial': 'Girdiğin notlardan hesaplandı.',
      'officialAverage': 'Karne ortalaması (şimdiye kadar)',
      'officialRecorded': 'Karne notu sayısı',
      'officialGrade': 'Resmî karne notu',
      'officialOnlyHint':
          'Burada karne notların geçerlidir. Tek tek notlar kayıtlı kalır.',
      'noOfficialGrades': 'Henüz resmî karne notu yok.',
      'unassignedLegacy': 'Dönemi olmayan eski notlar',
      'legacyDisclaimer': 'v0.5.0’dan kalan eski girdiler korunur; dönem o zaman kaydedilmiyordu. Önceki serbest ağırlıklar yeni okul tahmininde kullanılmaz.',
      'reportLegend': 'Dairede karne notu · Ø geçici ortalama',
      'excluded': 'Hariç',
      'deleteReportWarning':
          'Resmî karne notu silinsin mi? Diğer notlar kalır.',
    },
    'uk': {
      'editSubject': 'Редагувати предмет',
      'category': 'Категорія',
      'category_regular': 'Звичайний предмет',
      'category_sport': 'Спорт (виключено)',
      'category_religion': 'Релігія (виключено)',
      'category_differentiation': 'Диференціація (виключено)',
      'averageExclusionHint':
          'Спорт, релігія та диференціація не входять до середнього атестата.',
      'addSubjectFirst': 'Спершу додайте предмет у розділі Предмети.',
      'percentOptional': 'Відсоток (необов’язково)',
      'gradePriorityHint': 'Введена оцінка має пріоритет над відсотком. Усна робота — складова оцінювання.',
      'semester': 'Семестр',
      'provisional': 'Поточний середній бал',
      'forecastIsNotOfficial': 'Розраховано з введених оцінок.',
      'officialAverage': 'Середній бал атестата',
      'officialRecorded': 'Офіційних оцінок',
      'officialGrade': 'Офіційна оцінка',
      'officialOnlyHint':
          'Тут враховуються оцінки зі свідоцтва. Окремі оцінки зберігаються.',
      'noOfficialGrades': 'Поки немає офіційних оцінок.',
      'unassignedLegacy': 'Старі оцінки без семестру',
      'legacyDisclaimer': 'Старі записи з версії v0.5.0 зберігаються; семестр тоді не записувався. Попередні довільні ваги не використовуються в новому шкільному прогнозі.',
      'reportLegend': 'У колі — табельна оцінка · Ø попередній середній бал',
      'excluded': 'Виключено',
      'deleteReportWarning':
          'Видалити офіційну оцінку? Інші оцінки залишаться.',
    },
  };

  static String translate(String locale, String key) =>
      _extras[locale]?[key] ??
      _strings[locale]?[key] ??
      _extras['de']?[key] ??
      _strings['de']?[key] ??
      key;
}
