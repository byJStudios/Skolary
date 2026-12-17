import '../../shared/widgets/floating_modal_sheet.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/workspace_edit_gate.dart';

import '../../core/app_settings.dart';
import '../../core/microsoft_auth.dart';
import '../../data/school_repository.dart';
import '../../shared/l10n/school_translations.dart';
import '../../shared/layout/flex_layout.dart';

/// Attendance records stay on the device; this widget never calls Graph.
class JStudiosV060Absences extends StatefulWidget {
  const JStudiosV060Absences({
    super.key,
    required this.user,
    required this.settings,
    this.repository,
  });
  final MicrosoftUser user;
  final AppSettingsController settings;
  final JStudiosSchoolRepository? repository;

  @override
  State<JStudiosV060Absences> createState() => _JStudiosV060AbsencesState();
}

class _JStudiosV060AbsencesState extends State<JStudiosV060Absences> {
  JStudiosSchoolRepository? _repository;
  bool _ownsConnection = false;
  bool _loading = true;
  String? _error;
  List<JStudiosAttendance> _entries = const [];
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
      final records = await repo.attendance(semester: _semester);
      if (!mounted) {
        return;
      }
      setState(() {
        _entries = records;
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

  @override
  void didUpdateWidget(covariant JStudiosV060Absences oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.defaultSemester != widget.settings.defaultSemester) {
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

  String _labelStatus(String status) => switch (status) {
    'excused' => _word('Entschuldigt', 'Excused'),
    'unexcused' => _word('Unentschuldigt', 'Unexcused'),
    _ => _word('Offen', 'Pending'),
  };

  String _date(DateTime day) =>
      '${day.day.toString().padLeft(2, '0')}.'
      '${day.month.toString().padLeft(2, '0')}.${day.year}';

  String _description(JStudiosAttendance entry) {
    final kind = entry.kind == 'late'
        ? _word('Verspätung', 'Late arrival')
        : _word('Fehlzeit', 'Absence');
    final extra = entry.note.isEmpty ? '' : '\n${entry.note}';
    return '$kind · ${_labelStatus(entry.status)}$extra';
  }

  Future<String?> _chooseValue({
    required BuildContext parent,
    required String title,
    required String current,
    required List<(String, String)> options,
  }) => showSkolaryFloatingSheet<String>(
    context: parent,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(10),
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
                      : Theme.of(sheetContext).colorScheme.surface,
                  borderRadius: BorderRadius.circular(22),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    title: Text(label),
                    trailing: value == current
                        ? const Icon(Icons.check_circle_rounded)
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

  Future<void> _edit([JStudiosAttendance? original]) =>
      WorkspaceEditScope.run(context, () => _editImpl(original));

  Future<void> _editImpl([JStudiosAttendance? original]) async {
    final repo = _repository;
    if (repo == null) {
      return;
    }
    DateTime day = original?.day ?? DateTime.now();
    String status = original?.status ?? 'pending';
    String kind = original?.kind ?? 'absence';
    var lessonsText = '${original?.lessons ?? 1}';
    var noteText = original?.note ?? '';
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(
            original == null
                ? _word('Fehlzeit hinzufügen', 'Add attendance record')
                : _word('Fehlzeit bearbeiten', 'Edit attendance record'),
          ),
          content: SizedBox(
            width: 390,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: day,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null && context.mounted) {
                        setLocal(() => day = picked);
                      }
                    },
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(_date(day)),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('v060-attendance-lessons'),
                    initialValue: lessonsText,
                    onChanged: (value) => lessonsText = value,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: _word(
                        'Unterrichtsstunden (1–16)',
                        'Lessons (1–16)',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('v060-attendance-kind'),
                    onPressed: () async {
                      final chosen = await _chooseValue(
                        parent: context,
                        title: _word('Art', 'Type'),
                        current: kind,
                        options: [
                          ('absence', _word('Fehlzeit', 'Absence')),
                          ('late', _word('Verspätung', 'Late arrival')),
                        ],
                      );
                      if (chosen != null && context.mounted) {
                        setLocal(() => kind = chosen);
                      }
                    },
                    icon: const Icon(Icons.category_outlined),
                    label: Text(
                      kind == 'late'
                          ? _word('Verspätung', 'Late arrival')
                          : _word('Fehlzeit', 'Absence'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('v060-attendance-status'),
                    onPressed: () async {
                      final chosen = await _chooseValue(
                        parent: context,
                        title: _word('Status', 'Status'),
                        current: status,
                        options: [
                          for (final value in [
                            'pending',
                            'excused',
                            'unexcused',
                          ])
                            (value, _labelStatus(value)),
                        ],
                      );
                      if (chosen != null && context.mounted) {
                        setLocal(() => status = chosen);
                      }
                    },
                    icon: const Icon(Icons.checklist_rounded),
                    label: Text(_labelStatus(status)),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: noteText,
                    onChanged: (value) => noteText = value,
                    maxLines: 2,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: _word('Notiz (optional)', 'Note (optional)'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_word('Abbrechen', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('v060-attendance-save'),
              onPressed: () {
                final count = int.tryParse(lessonsText.trim());
                if (count == null || count < 1 || count > 16) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(
                        _word(
                          'Bitte 1 bis 16 Stunden eingeben.',
                          'Enter 1 to 16 lessons.',
                        ),
                      ),
                    ),
                  );
                  return;
                }
                Navigator.pop(context, true);
              },
              child: Text(_word('Speichern', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (result == true && mounted) {
      try {
        final count = int.parse(lessonsText.trim());
        if (original == null) {
          await repo.addAttendance(
            day: day,
            lessons: count,
            status: status,
            kind: kind,
            semester: _semester,
            note: noteText,
          );
        } else {
          await repo.updateAttendance(
            id: original.id,
            day: day,
            lessons: count,
            status: status,
            kind: kind,
            semester: _semester,
            note: noteText,
          );
        }
        await _refresh();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$error')));
        }
      }
    }
  }

  Future<void> _remove(JStudiosAttendance entry) =>
      WorkspaceEditScope.run(context, () => _removeImpl(entry));

  Future<void> _removeImpl(JStudiosAttendance entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_word('Eintrag löschen?', 'Delete this record?')),
        content: Text(
          _word('Diese Fehlzeit wird entfernt.', 'The record will be removed.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_word('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_word('Löschen', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _repository == null) {
      return;
    }
    try {
      await _repository!.deleteAttendance(entry.id);
      await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _entries
        .where((e) => e.kind == 'absence')
        .fold<int>(0, (sum, e) => sum + e.lessons);
    final unexcused = _entries
        .where((e) => e.kind == 'absence' && e.status == 'unexcused')
        .fold<int>(0, (sum, e) => sum + e.lessons);
    final pending = _entries
        .where((e) => e.kind == 'absence' && e.status == 'pending')
        .fold<int>(0, (sum, e) => sum + e.lessons);
    final summary = <Widget>[
      Text(
        _word('Fehlzeiten', 'Attendance'),
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      Text(_semester, style: Theme.of(context).textTheme.bodyMedium),
      const SizedBox(height: 16),
      if (_loading) const Center(child: CircularProgressIndicator()),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _metric(context, '$total', _word('Fehlstunden', 'Missed lessons')),
          _metric(context, '$unexcused', _word('Unentschuldigt', 'Unexcused')),
          _metric(context, '$pending', _word('Noch offen', 'Pending')),
          _metric(
            context,
            '${_entries.where((e) => e.kind == 'late').length}',
            _word('Verspätungen', 'Late arrivals'),
          ),
        ],
      ),
    ];
    final controls = <Widget>[
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          key: const ValueKey('v060-attendance-add'),
          onPressed: _repository == null ? null : () => _edit(),
          icon: const Icon(Icons.add_rounded),
          label: Text(_word('Eintrag hinzufügen', 'Add record')),
        ),
      ),
      const SizedBox(height: 16),
      if (!_loading && _entries.isEmpty)
        Text(
          _word(
            'Noch keine Fehlzeiten eingetragen.',
            'No attendance records yet.',
          ),
        ),
      for (final entry in _entries)
        Card(
          key: ValueKey('v060-attendance-${entry.id}'),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: ListTile(
            title: Text(
              '${_date(entry.day)} · ${entry.lessons} ${_word('Std.', 'lessons')}',
            ),
            subtitle: Text(_description(entry)),
            isThreeLine: entry.note.isNotEmpty,
            onTap: () => _edit(entry),
            trailing: IconButton(
              tooltip: _word('Löschen', 'Delete'),
              onPressed: () => _remove(entry),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ),
        ),
    ];
    return JStudiosV047AdaptivePanes(
      controlsFill: true,
      oled: widget.settings.themeMode == AppThemeMode.oled,
      information: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: summary,
      ),
      controls: ListView(padding: EdgeInsets.zero, children: controls),
      fallback: SafeArea(
        child: ListView(
          key: const ValueKey('v060-attendance-page'),
          padding: const EdgeInsets.all(20),
          children: [...summary, const SizedBox(height: 18), ...controls],
        ),
      ),
    );
  }

  Widget _metric(BuildContext context, String value, String label) => Container(
    width: 154,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primaryContainer
          .withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: Theme.of(context).textTheme.headlineMedium),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ],
    ),
  );
}
