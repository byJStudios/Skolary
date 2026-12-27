import '../../shared/widgets/subject_label.dart';
import 'floating_modal_sheet.dart';

import 'package:material_ui/material_ui.dart';

import '../../data/school_repository.dart';
import '../l10n/calendar_ui_strings.dart';

class JStudiosV075SubjectSelection {
  const JStudiosV075SubjectSelection(this.id);
  final int? id;
}

/// Shared subject selector for timetable and assessments. A null route result
/// means Cancel; a selection with id == null means explicitly unassigned.
class JStudiosV075SubjectPicker extends StatefulWidget {
  const JStudiosV075SubjectPicker({
    super.key,
    required this.subjects,
    this.labels = const {},
    required this.colors,
    this.selected,
    this.allowUnassigned = false,
    this.language = 'de',
  });

  final Map<int, ({String subject, String teacher})> labels;
  final List<JStudiosSubject> subjects;
  final Map<int, int> colors;
  final int? selected;
  final bool allowUnassigned;
  final String language;

  static Future<JStudiosV075SubjectSelection?> show(
    BuildContext context, {
    required List<JStudiosSubject> subjects,
    Map<int, int> colors = const {},
    Map<int, ({String subject, String teacher})> labels = const {},
    int? selected,
    bool allowUnassigned = false,
    String language = 'de',
  }) => showSkolaryFloatingSheet<JStudiosV075SubjectSelection>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.76,
      child: JStudiosV075SubjectPicker(
        subjects: subjects,
        labels: labels,
        colors: colors,
        selected: selected,
        allowUnassigned: allowUnassigned,
        language: language,
      ),
    ),
  );

  @override
  State<JStudiosV075SubjectPicker> createState() =>
      _JStudiosV075SubjectPickerState();
}

class _JStudiosV075SubjectPickerState extends State<JStudiosV075SubjectPicker> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = CalendarUiStrings(widget.language);
    final scheme = Theme.of(context).colorScheme;
    final query = _query.toLowerCase().trim();
    final visible =
        widget.subjects
            .where(
              (s) =>
                  s.name.toLowerCase().contains(query) ||
                  (widget.labels[s.id]?.subject.toLowerCase().contains(query) ??
                      false),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  u(CalendarUiMessage.chooseSubject),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: u(CalendarUiMessage.close),
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('v075-rc3-subject-search'),
            controller: _search,
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              labelText: u(CalendarUiMessage.searchSubject),
              prefixIcon: const Icon(Icons.search_rounded),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 9),
          Expanded(
            child: ListView(
              children: [
                if (widget.allowUnassigned && _query.isEmpty)
                  ListTile(
                    title: Text(u(CalendarUiMessage.unassignedSubject)),
                    leading: Icon(
                      Icons.remove_circle_outline,
                      color: scheme.onSurfaceVariant,
                    ),
                    selected: widget.selected == null,
                    trailing: widget.selected == null
                        ? Icon(
                            Icons.check_circle_rounded,
                            color: scheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.pop(
                      context,
                      const JStudiosV075SubjectSelection(null),
                    ),
                  ),
                for (final subject in visible)
                  ListTile(
                    key: ValueKey('v075-rc3-subject-${subject.id}'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    leading: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: Color(
                          widget.colors[subject.id] ??
                              scheme.primary.toARGB32(),
                        ),
                        shape: BoxShape.circle,
                      ),
                    ),
                    title: SubjectLabel(
                      subject.name,
                      widget.labels[subject.id]?.subject,
                    ),
                    selected: widget.selected == subject.id,
                    trailing: widget.selected == subject.id
                        ? Icon(
                            Icons.check_circle_rounded,
                            color: scheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.pop(
                      context,
                      JStudiosV075SubjectSelection(subject.id),
                    ),
                  ),
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(u(CalendarUiMessage.noSubject)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
