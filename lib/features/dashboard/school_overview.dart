import '../../shared/widgets/floating_modal_sheet.dart';
import '../../core/excuse_strings.dart';

import 'package:flutter/rendering.dart' show RenderProxyBox;

import 'dart:convert';

import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;

import 'package:xtal_dashboard/xtal_dashboard.dart' as xt;

import '../../core/app_strings.dart';
import '../../core/workspace_edit_gate.dart';
import '../../shared/widgets/subject_label.dart';
import '../../shared/design/workspace_header.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/microsoft_auth.dart';
import '../../data/school_repository.dart';
import '../../domain/grade_calculator.dart';
import '../../domain/grade_notation.dart';
import '../../shared/l10n/school_translations.dart';
import '../../shared/layout/flex_layout.dart';
import '../../shared/design/glass_panel.dart';

part 'overview_grid.dart';

/// Home metrics are read from SQLite on every mount and on manual refresh.
/// Never cache a second copy of school records in shared preferences.
class JStudiosV060Overview extends StatefulWidget {
  const JStudiosV060Overview({
    super.key,
    required this.user,
    required this.settings,
    this.repository,
    this.onOpenModule,
    this.syncStatus,
    this.onSyncRefresh,
    this.syncRevision = 0,
    this.startEditing = false,
    this.onEditStarted,
  });
  final MicrosoftUser user;
  final AppSettingsController settings;
  final JStudiosSchoolRepository? repository;
  final ValueChanged<String>? onOpenModule;
  final Widget? syncStatus;
  final Future<void> Function()? onSyncRefresh;
  final int syncRevision;
  final bool startEditing;
  final VoidCallback? onEditStarted;

  @override
  State<JStudiosV060Overview> createState() => _JStudiosV060OverviewState();
}

class _JStudiosV060OverviewState extends State<JStudiosV060Overview> {
  JStudiosSchoolRepository? _repository;
  final _grid = GlobalKey<_OverviewGridState>();
  final _editing = ValueNotifier(false);
  final _scroll = ScrollController();
  bool _ownsConnection = false;
  bool _loading = true;
  String? _error;
  Map<int, ({String subject, String teacher})> _subjectLabels = {};
  List<JStudiosSubject> _subjects = const [];
  List<JStudiosGrade> _grades = const [];
  List<JStudiosReportGrade> _reports = const [];
  List<JStudiosAttendance> _attendance = const [];
  JStudiosV070MinuteTotals _timedTotals = const JStudiosV070MinuteTotals();

  String get _semester => widget.settings.defaultSemester;
  String _word(String de, String en) =>
      JStudiosV060Translations.text(widget.settings.effectiveLanguage, de, en);

  @override
  void initState() {
    super.initState();
    unawaited(_open());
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
      _repository = opened;
      _ownsConnection = widget.repository == null;
      await _refresh();
    } catch (error) {
      if (!mounted) {
        if (opened != null && widget.repository == null) {
          await opened.close();
        }
        return;
      }
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _refresh() async {
    final repo = _repository;
    if (repo == null) {
      return;
    }
    try {
      final subjects = await repo.subjects();
      final labels = await JStudiosV070Store(repo).subjectLabels();
      final grades = await repo.grades();
      final reports = await repo.reportGrades(semester: _semester);
      final attendance = await repo.attendance(semester: _semester);
      final timedTotals = await JStudiosV070Store(repo)
          .minuteTotals(semester: _semester);
      if (!mounted) {
        return;
      }
      setState(() {
        _subjects = subjects;
        _subjectLabels = labels;
        _grades = grades;
        _reports = reports;
        _attendance = attendance;
        _timedTotals = timedTotals;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshWithSync() async {
    await widget.onSyncRefresh?.call();
    if (mounted) await _refresh();
  }

  @override
  void didUpdateWidget(covariant JStudiosV060Overview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.defaultSemester != widget.settings.defaultSemester ||
        oldWidget.syncRevision != widget.syncRevision) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _editing.dispose();
    _scroll.dispose();
    if (_ownsConnection && _repository != null) {
      unawaited(_repository!.close());
    }
    super.dispose();
  }

  String _fmt(double? value) => widget.settings.hideGradePreviews
      ? '•••'
      : value == null
      ? '–'
      : value.toStringAsFixed(2).replaceAll('.', ',');

  // Maintain the familiar integer lesson counts for legacy-only records.
  // Timed attendance is rendered as a decimal only when required.
  String _fmtLessonCount(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(2).replaceAll('.', ',');

  @override
  Widget build(BuildContext context) {
    final semesterGrades = _grades
        .where((grade) => grade.semester == _semester)
        .toList();
    final scoredSubjects = <(JStudiosSubject, double)>[];
    for (final subject in _subjects) {
      if (!subject.availableIn(_semester)) continue;
      final value = GradeCalculator.provisionalAverage(
        semesterGrades.where((grade) => grade.subjectId == subject.id),
      );
      if (value != null) {
        scoredSubjects.add((subject, value));
      }
    }
    if (!widget.settings.hideGradePreviews) {
      scoredSubjects.sort((a, b) => a.$2.compareTo(b.$2));
    }
    final missed = _attendance
        .where((a) => a.kind == 'absence')
        .fold<int>(0, (sum, entry) => sum + entry.lessons);
    final unexcused = _attendance
        .where((a) => a.kind == 'absence' && a.status == 'unexcused')
        .fold<int>(0, (sum, entry) => sum + entry.lessons);
    final missedHours = missed + _timedTotals.totalMinutes / 45.0;
    final unexcusedHours = unexcused + _timedTotals.unexcusedMinutes / 45.0;
    final estimate = GradeCalculator.provisionalAverage(semesterGrades);
    final official = GradeCalculator.officialAverage(_subjects, _reports);

    final flat = SafeArea(
      child: RefreshIndicator(
        onRefresh: _refreshWithSync,
        child: HeaderViewport(
          builder: (top) => ListView(
            controller: _scroll,
            key: const ValueKey('v060-overview'),
            padding: EdgeInsets.fromLTRB(
              20,
              top + 20,
              20,
              MediaQuery.sizeOf(context).width < 600 ? 150 : 30,
            ),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _word('Übersicht', 'Overview'),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        Text(
                          _semester,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: _editing,
                    builder: (ctx, active, _) {
                      final t = AppStrings(widget.settings.effectiveLanguage);
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (active) ...[
                            IconButton(
                              tooltip: t('reset'),
                              onPressed: () => _grid.currentState?.reset(),
                              icon: const Icon(Icons.restore),
                            ),
                            IconButton(
                              key: const ValueKey('overview-add'),
                              tooltip:
                                  "${MaterialLocalizations.of(ctx).showMenuTooltip} +",
                              icon: const Icon(Icons.add),
                              onPressed: () =>
                                  _grid.currentState?.choose(add: true),
                            ),
                            IconButton(
                              key: const ValueKey('overview-settings'),
                              tooltip:
                                  "${AppStrings(widget.settings.effectiveLanguage)('editOverview')} · ${AppStrings(widget.settings.effectiveLanguage)('settings')}",
                              onPressed: () async {
                                await _grid.currentState?.choose();
                                if (mounted) setState(() {});
                              },
                              icon: const Icon(Icons.settings_outlined),
                            ),
                          ],
                          IconButton(
                            key: const ValueKey('overview-edit'),
                            tooltip: active
                                ? MaterialLocalizations.of(ctx).okButtonLabel
                                : t('editOverview'),
                            onPressed: () => _grid.currentState?.toggle(),
                            icon: Icon(
                              active ? Icons.check : Icons.edit_outlined,
                            ),
                          ),
                          if (!active)
                            IconButton(
                              tooltip: _word('Aktualisieren', 'Refresh'),
                              onPressed: _repository == null
                                  ? null
                                  : _refreshWithSync,
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),
              if (widget.syncStatus != null) widget.syncStatus!,
              if (_loading) const Center(child: CircularProgressIndicator()),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              _OverviewGrid(
                key: _grid,
                editing: _editing,
                settings: widget.settings,
                controller: _scroll,
                startEditing: widget.startEditing,
                onEditStarted: widget.onEditStarted,
                subjectCount: scoredSubjects.length,
                cards: {
                  'average': (
                    _word('Aktueller Notenschnitt', 'Current grade average'),
                    Icons.school_outlined,
                    _tile(
                      context,
                      Icons.school_outlined,
                      _fmt(estimate),
                      _word('Aktueller Notenschnitt', 'Current grade average'),
                    ),
                  ),
                  'report': (
                    _word('Zeugnisdurchschnitt', 'Report average'),
                    Icons.verified_outlined,
                    _tile(
                      context,
                      Icons.verified_outlined,
                      _fmt(official),
                      _word('Zeugnisdurchschnitt', 'Report average'),
                    ),
                  ),
                  'subjects': (
                    _word('Fächer', 'Subjects'),
                    Icons.book_outlined,
                    _tile(
                      context,
                      Icons.book_outlined,
                      '${_subjects.where((s) => s.availableIn(_semester)).length}',
                      _word('Fächer', 'Subjects'),
                    ),
                  ),
                  'grades': (
                    _word('Leistungsnachweise', 'Grade entries'),
                    Icons.format_list_numbered_rounded,
                    _tile(
                      context,
                      Icons.format_list_numbered_rounded,
                      '${semesterGrades.length}',
                      _word('Leistungsnachweise', 'Grade entries'),
                    ),
                  ),
                  'absence': (
                    _word('Fehlstunden', 'Missed lessons'),
                    Icons.event_busy_outlined,
                    _tile(
                      context,
                      Icons.event_busy_outlined,
                      _fmtLessonCount(missedHours),
                      _word('Fehlstunden', 'Missed lessons'),
                    ),
                  ),
                  'unexcused': (
                    _word('Unentschuldigt', 'Unexcused'),
                    Icons.error_outline_rounded,
                    _tile(
                      context,
                      Icons.error_outline_rounded,
                      _fmtLessonCount(unexcusedHours),
                      _word('Unentschuldigt', 'Unexcused'),
                    ),
                  ),
                  'bySubject': (
                    _word('Noten nach Fach', 'Grades by subject'),
                    Icons.bar_chart,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _word('Noten nach Fach', 'Grades by subject'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 10),
                        if (scoredSubjects.isEmpty)
                          Text(
                            _word(
                              'Noch keine Noten für dieses Halbjahr.',
                              'No grades in this semester yet.',
                            ),
                          ),
                        for (final (subject, value) in scoredSubjects)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final grade =
                                    widget.settings.hideGradePreviews ||
                                        widget.settings.decimalSubjects
                                    ? _fmt(value)
                                    : JStudiosGradeNotation.written(value);
                                double measure(String text) {
                                  final painter = TextPainter(
                                    text: TextSpan(
                                      text: text,
                                      style: DefaultTextStyle.of(context).style,
                                    ),
                                    maxLines: 1,
                                    textDirection: Directionality.of(context),
                                    textScaler: MediaQuery.textScalerOf(
                                      context,
                                    ),
                                    locale: Localizations.maybeLocaleOf(
                                      context,
                                    ),
                                  )..layout();
                                  final width =
                                      painter.width.ceilToDouble() + 2;
                                  painter.dispose();
                                  return width;
                                }

                                final code =
                                    _subjectLabels[subject.id]?.subject
                                        .trim() ??
                                    '';
                                final gradeWidth = measure('0,00') + 8;
                                // Switch the whole chart together so every bar keeps the same scale.
                                final stacked =
                                    box.maxWidth < gradeWidth + 220 ||
                                    scoredSubjects.any((entry) {
                                      final short =
                                          _subjectLabels[entry.$1.id]?.subject
                                              .trim() ??
                                          '';
                                      return short.isNotEmpty &&
                                          measure(short) > box.maxWidth * .38 &&
                                          measure(entry.$1.name) >
                                              box.maxWidth * .38;
                                    });
                                final available = stacked
                                    ? box.maxWidth - gradeWidth - 12
                                    : box.maxWidth * .38;
                                final label =
                                    measure(subject.name) <= available ||
                                        code.isEmpty
                                    ? subject.name
                                    : code;

                                final bar = LinearProgressIndicator(
                                  minHeight: 7,
                                  borderRadius: BorderRadius.circular(20),
                                  value: widget.settings.hideGradePreviews
                                      ? 0
                                      : (7 - value) / 6,
                                );
                                return Column(
                                  children: [
                                    Row(
                                      children: [
                                        SizedBox(
                                          width: available.clamp(
                                            0.0,
                                            box.maxWidth,
                                          ),
                                          child: FittedBox(
                                            alignment: AlignmentDirectional
                                                .centerStart,
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              label,
                                              semanticsLabel: subject.name,
                                              maxLines: 1,
                                              softWrap: false,
                                            ),
                                          ),
                                        ),
                                        if (!stacked) ...[
                                          const SizedBox(width: 8),
                                          Expanded(child: bar),
                                        ],
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: gradeWidth,
                                          child: Text(
                                            grade,
                                            textAlign: TextAlign.end,
                                            maxLines: 1,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (stacked) ...[
                                      const SizedBox(height: 6),
                                      bar,
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                        const SizedBox(height: 12),
                        Text(
                          _word(
                            'Vorläufige Durchschnitte ohne Zeugnisnoten.',
                            'Provisional averages exclude report grades.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  'actions': (
                    AppStrings(widget.settings.effectiveLanguage)(
                      'quickActions',
                    ),
                    Icons.bolt,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          AppStrings(widget.settings.effectiveLanguage)(
                            'quickActions',
                          ),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 10),
                        LayoutBuilder(
                          builder: (context, bounds) => Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final id in [
                                'excuses',
                                ...widget.settings.dashboard.actions,
                              ])
                                if (widget.settings.isNavigationEnabled(id))
                                  SizedBox(
                                    width:
                                        (bounds.maxWidth + 8) /
                                            math.max(
                                              1,
                                              ((bounds.maxWidth + 8) / 264)
                                                  .floor(),
                                            ) -
                                        8,
                                    child: FilledButton.tonalIcon(
                                      style: FilledButton.styleFrom(
                                        alignment: Alignment.centerLeft,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                      ),
                                      icon: Icon(switch (id) {
                                        'excuses' => Icons.description_outlined,
                                        'grades' => Icons.school_outlined,
                                        'report' => Icons.verified_outlined,
                                        _ => Icons.book_outlined,
                                      }),
                                      label: Text(
                                        id == 'excuses'
                                            ? ExcuseStrings(
                                                widget
                                                    .settings
                                                    .effectiveLanguage,
                                              )(ExcuseMessage.title)
                                            : AppStrings(
                                                widget
                                                    .settings
                                                    .effectiveLanguage,
                                              )(id),
                                      ),
                                      onPressed: () =>
                                          widget.onOpenModule?.call(
                                            id == 'report' ? 'reports' : id,
                                          ),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                },
              ),
            ],
          ),
        ),
      ),
    );
    return JStudiosV047AdaptivePanes(
      oled: widget.settings.themeMode == AppThemeMode.oled,
      controlsFill: true,
      fallback: flat,
      information: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _word('Übersicht', 'Overview'),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              IconButton(
                onPressed: _repository == null ? null : _refresh,
                tooltip: _word('Aktualisieren', 'Refresh'),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          Text(_semester, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          _tile(
            context,
            Icons.school_outlined,
            _fmt(estimate),
            _word('Aktueller Notenschnitt', 'Current grade average'),
          ),
          const SizedBox(height: 8),
          _tile(
            context,
            Icons.event_busy_outlined,
            _fmtLessonCount(missedHours),
            _word('Fehlstunden', 'Missed lessons'),
          ),
          const SizedBox(height: 8),
          _tile(
            context,
            Icons.book_outlined,
            '${_subjects.where((s) => s.availableIn(_semester)).length}',
            _word('Fächer', 'Subjects'),
          ),
        ],
      ),
      controls: ListView(
        padding: EdgeInsets.zero,
        children: [
          Text(
            _word('Noten nach Fach', 'Grades by subject'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (scoredSubjects.isEmpty)
            Text(
              _word(
                'Noch keine Noten für dieses Halbjahr.',
                'No grades in this semester yet.',
              ),
            ),
          for (final (subject, value) in scoredSubjects)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: SubjectLabel(
                      subject.name,
                      _subjectLabels[subject.id]?.subject,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 4,
                    child: LinearProgressIndicator(
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(20),
                      value: widget.settings.hideGradePreviews
                          ? 0
                          : (7 - value) / 6,
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 44),
                    child: Text(
                      _fmt(value),
                      maxLines: 1,
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 18),
          _tile(
            context,
            Icons.verified_outlined,
            _fmt(official),
            _word('Zeugnisdurchschnitt', 'Report average'),
          ),
          const SizedBox(height: 10),
          _tile(
            context,
            Icons.error_outline_rounded,
            _fmtLessonCount(unexcusedHours),
            _word('Unentschuldigt', 'Unexcused'),
          ),
        ],
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    IconData icon,
    String value,
    String label,
  ) {
    final colors = Theme.of(context).colorScheme;
    final destination = switch (icon) {
      Icons.school_outlined => 'grades',
      Icons.verified_outlined => 'reports',
      Icons.book_outlined => 'subjects',
      Icons.format_list_numbered_rounded => 'grades',
      Icons.event_busy_outlined => 'absences',
      Icons.error_outline_rounded => 'unexcused',
      _ => null,
    };
    return SizedBox(
      key: ValueKey('v070-metric-$label'),
      width: double.infinity,
      child: Semantics(
        button: destination != null && widget.onOpenModule != null,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: destination == null || widget.onOpenModule == null
              ? null
              : () => widget.onOpenModule!(destination),
          child: JStudiosV072GlassPanel(
            radius: 24,
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(
              builder: (context, bounds) {
                final large = bounds.minHeight >= 190;
                final mark = Icon(
                  icon,
                  size: large ? 32 : 22,
                  color: colors.primary,
                );
                final number = Text(
                  value,
                  style: large
                      ? Theme.of(context).textTheme.displaySmall
                      : Theme.of(context).textTheme.headlineSmall,
                );
                final caption = Text(
                  label,
                  softWrap: false,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge,
                );
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: [
                    CrossAxisAlignment.start,
                    CrossAxisAlignment.center,
                    CrossAxisAlignment.end,
                  ][widget.settings.metricAlignment],
                  children: [
                    Tooltip(
                      message: label,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: [
                          Alignment.centerLeft,
                          Alignment.center,
                          Alignment.centerRight,
                        ][widget.settings.metricAlignment],
                        child: DefaultTextStyle.merge(
                          overflow: TextOverflow.visible,
                          child: caption,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: [
                        MainAxisAlignment.start,
                        MainAxisAlignment.center,
                        MainAxisAlignment.end,
                      ][widget.settings.metricAlignment],
                      children: [
                        mark,
                        const SizedBox(width: 8),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: number,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
