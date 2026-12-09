import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_settings.dart';
import '../../core/microsoft_auth.dart';
import '../../data/school_repository.dart';
import '../../domain/grade_calculator.dart';
import '../../shared/l10n/school_translations.dart';
import '../../shared/layout/flex_layout.dart';
import '../../shared/design/glass_panel.dart';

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
  });
  final MicrosoftUser user;
  final AppSettingsController settings;
  final JStudiosSchoolRepository? repository;
  final ValueChanged<String>? onOpenModule;
  final Widget? syncStatus;
  final Future<void> Function()? onSyncRefresh;
  final int syncRevision;

  @override
  State<JStudiosV060Overview> createState() => _JStudiosV060OverviewState();
}

class _JStudiosV060OverviewState extends State<JStudiosV060Overview> {
  JStudiosSchoolRepository? _repository;
  bool _ownsConnection = false;
  bool _loading = true;
  String? _error;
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
    if (_ownsConnection && _repository != null) {
      unawaited(_repository!.close());
    }
    super.dispose();
  }

  String _fmt(double? value) =>
      value == null ? '–' : value.toStringAsFixed(2).replaceAll('.', ',');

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
      final value = GradeCalculator.provisionalAverage(
        semesterGrades.where((grade) => grade.subjectId == subject.id),
      );
      if (value != null) {
        scoredSubjects.add((subject, value));
      }
    }
    scoredSubjects.sort((a, b) => a.$2.compareTo(b.$2));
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
        child: ListView(
          key: const ValueKey('v060-overview'),
          padding: EdgeInsets.fromLTRB(
            20,
            20,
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
                IconButton(
                  tooltip: _word('Aktualisieren', 'Refresh'),
                  onPressed: _repository == null ? null : _refreshWithSync,
                  icon: const Icon(Icons.refresh_rounded),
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
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final columns = width >= 1100
                    ? 4
                    : width >= 650
                    ? 3
                    : width >= 315
                    ? 2
                    : 1;
                final tileWidth = (width - (columns - 1) * 12) / columns;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: tileWidth,
                      child: _tile(
                        context,
                        Icons.school_outlined,
                        _fmt(estimate),
                        _word(
                          'Aktueller Notenschnitt',
                          'Current grade average',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: tileWidth,
                      child: _tile(
                        context,
                        Icons.verified_outlined,
                        _fmt(official),
                        _word('Zeugnisdurchschnitt', 'Report average'),
                      ),
                    ),
                    SizedBox(
                      width: tileWidth,
                      child: _tile(
                        context,
                        Icons.book_outlined,
                        '${_subjects.length}',
                        _word('Fächer', 'Subjects'),
                      ),
                    ),
                    SizedBox(
                      width: tileWidth,
                      child: _tile(
                        context,
                        Icons.format_list_numbered_rounded,
                        '${semesterGrades.length}',
                        _word('Leistungsnachweise', 'Grade entries'),
                      ),
                    ),
                    SizedBox(
                      width: tileWidth,
                      child: _tile(
                        context,
                        Icons.event_busy_outlined,
                        _fmtLessonCount(missedHours),
                        _word('Fehlstunden', 'Missed lessons'),
                      ),
                    ),
                    SizedBox(
                      width: tileWidth,
                      child: _tile(
                        context,
                        Icons.error_outline_rounded,
                        _fmtLessonCount(unexcusedHours),
                        _word('Unentschuldigt', 'Unexcused'),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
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
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(
                        subject.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: LinearProgressIndicator(
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(20),
                        value: (7 - value) / 6,
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 44,
                      child: Text(_fmt(value), textAlign: TextAlign.end),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(
              _word(
                'Aus den eingetragenen Noten berechnet. Die Zeugnisnoten stehen separat.',
                'Calculated from entered grades. Official report grades are shown separately.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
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
            '${_subjects.length}',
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
                    child: Text(
                      subject.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(20),
                      value: (7 - value) / 6,
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 45,
                    child: Text(_fmt(value), textAlign: TextAlign.end),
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
          borderRadius: BorderRadius.circular(26),
          onTap: destination == null || widget.onOpenModule == null
              ? null
              : () => widget.onOpenModule!(destination),
          child: JStudiosV072GlassPanel(
            radius: 26,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 24, color: colors.primary),
                const SizedBox(height: 8),
                Text(value, style: Theme.of(context).textTheme.headlineMedium),
                Text(label, style: Theme.of(context).textTheme.labelMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
