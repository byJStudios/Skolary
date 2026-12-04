import 'package:material_ui/material_ui.dart';

/// Presentation-only toolbar; calendar state and persistence stay in the page.
class CalendarCompactWeekToolbar extends StatelessWidget {
  const CalendarCompactWeekToolbar({
    super.key,
    required this.weekLabel,
    required this.translate,
    required this.onPreviousWeek,
    required this.onNextWeek,
    required this.onChooseDate,
    required this.onToday,
    required this.onDayView,
    required this.onTemplates,
    required this.onRecordAbsence,
  });

  final String weekLabel;
  final String Function(String) translate;
  final VoidCallback onPreviousWeek;
  final VoidCallback onNextWeek;
  final VoidCallback onChooseDate;
  final VoidCallback onToday;
  final VoidCallback onDayView;
  final VoidCallback onTemplates;
  final VoidCallback onRecordAbsence;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                key: const ValueKey('v075-rc3-previous-week'),
                tooltip: translate('previousWeek'),
                onPressed: onPreviousWeek,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      translate('timetable'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      weekLabel,
                      style: Theme.of(context).textTheme.labelMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: translate('nextWeek'),
                onPressed: onNextWeek,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
              IconButton(
                tooltip: translate('chooseDate'),
                onPressed: onChooseDate,
                icon: const Icon(Icons.calendar_month_outlined),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onToday,
                  icon: const Icon(Icons.today_outlined, size: 17),
                  label: Text(translate('today')),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onDayView,
                  icon: const Icon(Icons.view_day_outlined, size: 17),
                  label: Text(translate('shortDayView')),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: translate('templates'),
                icon: const Icon(Icons.more_horiz_rounded),
                onSelected: (action) {
                  if (action == 'templates') {
                    onTemplates();
                  } else if (action == 'absence') {
                    onRecordAbsence();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'templates',
                    child: Text(translate('templates')),
                  ),
                  PopupMenuItem(
                    value: 'absence',
                    child: Text(translate('recordAbsence')),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
