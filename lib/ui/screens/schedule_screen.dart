import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/explain.dart' show dayReason;
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/task_style.dart';
import '../../core/config.dart';
import '../../core/i18n.dart' as i18n;
import 'assign_sheet.dart';
import 'week_planner_screens.dart';
import 'result_screen.dart';

/// Days the schedule shows: the manager's horizon, up to 5 days ahead
/// (challenge details §1.1), the same days the week planner plans.
const int scheduleDays = plannerDays;

/// The manager's Schedule tab: 5 days from the week planner's "From" day,
/// one row per technician, each
/// job as a task-coloured block with a dot for whether the weather fits it.
/// Picking a task adds a weather row: the days it can and cannot be done,
/// which explains why jobs sit where they do.
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  /// The task whose weather row is shown; null shows jobs only.
  String? _taskId;

  /// The day whose details are shown under the grid.
  DateTime? _day;

  /// Day verdicts per task for the current site and week.
  final Map<String, WeekResult> _weather = {};
  final Set<String> _loading = {};
  String _weatherKey = '';
  bool _seeding = false;

  /// Loads the day verdicts for [taskIds] that are not loaded yet.
  void _ensureWeather(AppState app, Iterable<String> taskIds) {
    final key = '${app.form.siteId}|${app.weekFrom}';
    if (key != _weatherKey) {
      _weatherKey = key;
      _weather.clear();
    }
    for (final id in taskIds) {
      final task = app.rules.tasks[id];
      if (task == null || _weather.containsKey(id) || _loading.contains(id)) continue;
      _loading.add(id);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final week = await app.checkDays(app.siteById(app.form.siteId), task, app.weekFrom, scheduleDays);
          if (mounted && key == _weatherKey) setState(() => _weather[id] = week);
        } on Object {
          // No forecast for these days: the row stays grey.
        } finally {
          _loading.remove(id);
        }
      });
    }
  }

  /// The verdict of [taskId] on [day] at the current site, if loaded.
  Assessment? _verdict(String taskId, DateTime day) {
    final week = _weather[taskId];
    if (week == null) return null;
    for (final d in week.days) {
      if (d.day == day) return d.assessment;
    }
    return null;
  }

  /// Opens the day detail of [taskId] on [day] (the same screen as a day on
  /// the Plan tab: verdict, reasons, timeline, limits, Assign/Unassign).
  void _openTask(String taskId, DateTime day) {
    final week = _weather[taskId];
    final d = week?.days.where((d) => d.day == day).firstOrNull;
    if (week == null || d?.assessment == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ResultScreen(
        result: CheckResult(d!.assessment!, week.snapshot),
        forManager: true,
        turn: d.turn,
        backLabel: 'Schedule',
      ),
    ));
  }

  Future<void> _seed(AppState app) async {
    setState(() => _seeding = true);
    final added = await app.seedDemoWeek();
    if (!mounted) return;
    setState(() => _seeding = false);
    showToast(
      context,
      added == 0 ? 'No day with suitable weather for the example jobs.' : 'Added $added example jobs.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final today = app.clock.today;
    final days = [for (var i = 0; i < scheduleDays; i++) app.weekFrom.add(Duration(days: i))];
    final people = app.assignablePeople;
    final weekJobs = [
      for (final j in app.assigned)
        if (!siteDay(j.start).isBefore(days.first) && siteDay(j.start).isBefore(days.last.add(const Duration(days: 1)))) j,
    ];
    final site = app.siteById(app.form.siteId);
    _ensureWeather(app, {
      ?_taskId,
      for (final j in weekJobs)
        if (j.siteId == site.id) j.taskId,
    });
    final selectedDay = _day != null && days.contains(_day) ? _day! : null;

    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 4, AppSizes.page, 24),
              children: [
                Text(i18n.t('{n} days from {day}', {'n': scheduleDays, 'day': formatDate(days.first)}), style: AppText.title2),
                Text(site.label, style: AppText.subhead),
                const SizedBox(height: 12),
                // The automatic week planner: jobs in, a safe slot and a
                // technician out. Each job sits in its Go window.
                FilledButton.icon(
                  key: const ValueKey('plan-week'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.text,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(AppSizes.touch),
                    textStyle: AppText.headline,
                  ),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WeekJobsScreen())),
                  icon: const Icon(Icons.auto_fix_high_rounded),
                  label: Text(i18n.t('Plan the week')),
                ),
                const SizedBox(height: 12),
                _TaskFilter(tasks: app.planTasks, selected: _taskId, onChanged: (id) => setState(() => _taskId = id)),
                const SizedBox(height: 12),
                _Grid(
                  days: days,
                  today: today,
                  people: people,
                  jobs: weekJobs,
                  siteId: site.id,
                  task: _taskId == null ? null : app.rules.tasks[_taskId],
                  verdict: _verdict,
                  selectedDay: selectedDay,
                  onDay: (d) => setState(() => _day = d == _day ? null : d),
                ),
                if (!weekJobs.any((j) => j.simulated)) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const ValueKey('seed-week'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.text,
                      minimumSize: const Size.fromHeight(AppSizes.touch),
                      side: const BorderSide(color: AppColors.text),
                      textStyle: AppText.headline,
                    ),
                    onPressed: _seeding ? null : () => _seed(app),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: Text(i18n.t('Add an example week')),
                  ),
                ],
                if (selectedDay != null) ...[
                  const SizedBox(height: 16),
                  _DayDetail(
                    day: selectedDay,
                    today: today,
                    jobs: [
                      for (final j in weekJobs)
                        if (siteDay(j.start) == selectedDay) j,
                    ]..sort((a, b) => a.start.compareTo(b.start)),
                    task: _taskId == null ? null : app.rules.tasks[_taskId],
                    siteId: site.id,
                    verdict: _verdict,
                    onOpen: (taskId) => _openTask(taskId, selectedDay),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A dropdown of the tasks: picking one shows when it fits. "All jobs"
/// shows the jobs only. Each entry carries its colour code (the legend).
class _TaskFilter extends StatelessWidget {
  final List<TaskRule> tasks;
  final String? selected;
  final ValueChanged<String?> onChanged;

  const _TaskFilter({required this.tasks, required this.selected, required this.onChanged});

  static const _all = '';

  static Widget _badge(TaskStyle style) => Container(
        width: 26,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: style.color, borderRadius: BorderRadius.circular(5)),
        child: Text(style.code, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
      );

  @override
  Widget build(BuildContext context) {
    final current = selected == null ? null : tasks.where((t) => t.id == selected).firstOrNull;
    return DropdownMenu<String>(
      key: const ValueKey('schedule-task'),
      initialSelection: selected ?? _all,
      label: Text(i18n.t('Show when a task fits')),
      expandedInsets: EdgeInsets.zero,
      textStyle: AppText.body,
      leadingIcon: current == null
          ? null
          : Padding(padding: const EdgeInsets.only(left: 12, right: 4), child: _badge(TaskStyle.of(current.id, current.label))),
      dropdownMenuEntries: [
        const DropdownMenuEntry(value: _all, label: 'All jobs'),
        for (final t in tasks)
          DropdownMenuEntry(value: t.id, label: t.label, leadingIcon: _badge(TaskStyle.of(t.id, t.label))),
      ],
      onSelected: (id) => onChanged(id == null || id == _all ? null : id),
    );
  }
}

Color _verdictFill(Assessment? a) => switch (a?.decision) {
  null => AppColors.greyFill,
  Decision.go => a!.caution ? AppColors.delayFill : AppColors.goFill,
  Decision.delay => AppColors.delayFill,
  Decision.noGo => AppColors.noGoFill,
};

IconData _verdictIcon(Assessment? a) => switch (a?.decision) {
  null => Icons.remove_rounded,
  Decision.go => a!.caution ? Icons.warning_rounded : Icons.check_rounded,
  Decision.delay => Icons.schedule_rounded,
  Decision.noGo => Icons.close_rounded,
};

/// Days across, technicians down. With a task picked, a weather row on top
/// and jobs of other tasks faded.
class _Grid extends StatelessWidget {
  final List<DateTime> days;
  final DateTime today;
  final List<String> people;
  final List<AssignedJob> jobs;
  final String siteId;
  final TaskRule? task;
  final Assessment? Function(String taskId, DateTime day) verdict;
  final DateTime? selectedDay;
  final ValueChanged<DateTime> onDay;

  const _Grid({
    required this.days,
    required this.today,
    required this.people,
    required this.jobs,
    required this.siteId,
    required this.task,
    required this.verdict,
    required this.selectedDay,
    required this.onDay,
  });

  static const _nameWidth = 58.0;
  static const _rowHeight = 52.0;

  Widget _cell(DateTime day, Widget child, {Color? color}) {
    final selected = day == selectedDay;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onDay(day),
        child: Container(
          height: _rowHeight,
          margin: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            color: color ?? (selected ? AppColors.fill : null),
            borderRadius: BorderRadius.circular(8),
            border: selected ? Border.all(color: AppColors.text, width: 2) : null,
          ),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = task;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.cardBorder),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        children: [
          // Day header.
          Row(
            children: [
              const SizedBox(width: _nameWidth),
              for (final d in days)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onDay(d),
                    child: Column(
                      children: [
                        Text(
                          formatWeekdayShort(d),
                          style: AppText.footnote.copyWith(
                            color: AppColors.text,
                            fontWeight: d == today ? FontWeight.w800 : FontWeight.w500,
                          ),
                        ),
                        Text(
                          '${d.day}',
                          style: AppText.headline.copyWith(fontWeight: d == today ? FontWeight.w800 : FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (t != null)
            Row(
              key: const ValueKey('weather-row'),
              children: [
                SizedBox(
                  width: _nameWidth,
                  child: Text(
                    'Weather\n${TaskStyle.of(t.id, t.label).code}',
                    style: AppText.footnote.copyWith(color: AppColors.text, fontWeight: FontWeight.w600),
                  ),
                ),
                for (final d in days)
                  () {
                    final a = verdict(t.id, d);
                    return _cell(d, Icon(_verdictIcon(a), color: AppColors.text, size: 22), color: _verdictFill(a));
                  }(),
              ],
            ),
          for (final p in people)
            Row(
              children: [
                SizedBox(
                  width: _nameWidth,
                  child: Text(
                    p.split(' ').first,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.subhead.copyWith(color: AppColors.text, fontWeight: FontWeight.w600),
                  ),
                ),
                for (final d in days)
                  _cell(
                    d,
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final j in jobs)
                          if (j.assignee == p && siteDay(j.start) == d)
                            _JobBlock(
                              job: j,
                              faded: t != null && j.taskId != t.id,
                              fits: j.siteId == siteId ? verdict(j.taskId, d) : null,
                            ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A job in the grid: its task colour and code, with a dot for the weather
/// verdict of that task on that day (green fits, orange tight, red not).
class _JobBlock extends StatelessWidget {
  final AssignedJob job;
  final bool faded;
  final Assessment? fits;

  const _JobBlock({required this.job, required this.faded, required this.fits});

  @override
  Widget build(BuildContext context) {
    final style = TaskStyle.of(job.taskId, job.taskLabel);
    return Opacity(
      opacity: faded ? 0.25 : 1,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 1),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(color: style.color, borderRadius: BorderRadius.circular(6)),
            child: Text(
              style.code,
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          // The weather dot on the block's corner.
          if (fits != null)
            Positioned(
              top: -2,
              right: -4,
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: _verdictFill(fits),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.text, width: 1),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The picked day: whether the picked task fits (and why), and every job
/// that day with the weather for its task, each with Unassign.
class _DayDetail extends StatelessWidget {
  final DateTime day;
  final DateTime today;
  final List<AssignedJob> jobs;
  final TaskRule? task;
  final String siteId;
  final Assessment? Function(String taskId, DateTime day) verdict;

  /// Opens the details of a task on this day.
  final ValueChanged<String> onOpen;

  const _DayDetail({
    required this.day,
    required this.today,
    required this.jobs,
    required this.task,
    required this.siteId,
    required this.verdict,
    required this.onOpen,
  });

  static const _chevron = Icon(Icons.chevron_right, color: AppColors.grey, size: 22);

  static String _why(Assessment a) {
    final slot = a.workSlot;
    return switch (a.decision) {
      Decision.go => 'Fits ${formatSlot(slot!.start, slot.end)}${a.caution ? ', close to a limit' : ''}',
      Decision.delay => 'Fits ${formatSlot(slot!.start, slot.end)}, later start',
      Decision.noGo => 'Does not fit: ${dayReason(a)}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final t = task;
    final a = t == null ? null : verdict(t.id, day);
    return InsetCard(
      key: const ValueKey('day-detail'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Text(
            formatRelativeDay(day, today) == formatDate(day)
                ? formatDateLong(day)
                : '${formatRelativeDay(day, today)}, ${formatDate(day)}',
            style: AppText.title3,
          ),
        ),
        if (t != null)
          InkWell(
            key: const ValueKey('schedule-task-detail'),
            onTap: a == null ? null : () => onOpen(t.id),
            child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: _verdictFill(a), shape: BoxShape.circle),
                  child: Icon(_verdictIcon(a), color: AppColors.text, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.label, style: AppText.headline),
                      Text(
                        a == null ? 'No forecast for this day' : _why(a),
                        style: AppText.subhead.copyWith(color: AppColors.text),
                      ),
                    ],
                  ),
                ),
                if (a != null && a.workSlot != null)
                  FilledButton(
                    key: const ValueKey('schedule-assign'),
                    style: FilledButton.styleFrom(backgroundColor: AppColors.text, foregroundColor: Colors.white),
                    onPressed: () => showAssignSheet(context, a),
                    child: Text(i18n.t('Assign')),
                  ),
                if (a != null) ...[const SizedBox(width: 4), _chevron],
              ],
            ),
          ),
          ),
        if (jobs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Text(i18n.t('No jobs this day.'), style: AppText.body),
          ),
        for (final j in jobs)
          () {
            final style = TaskStyle.of(j.taskId, j.taskLabel);
            final v = j.siteId == siteId ? verdict(j.taskId, day) : null;
            // Tap a job for its task's details on this day (jobs at this site).
            return InkWell(
              key: ValueKey('schedule-job-${j.id}'),
              onTap: v == null ? null : () => onOpen(j.taskId),
              child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: style.color, borderRadius: BorderRadius.circular(8)),
                    child: Text(
                      style.code,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${j.assignee} · ${formatSlot(j.start, j.end)}', style: AppText.headline),
                        Row(
                          children: [
                            if (v != null) ...[
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(color: _verdictFill(v), shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                v == null
                                    ? j.taskLabel
                                    : '${j.taskLabel}: ${_why(v).replaceFirst('Fits', 'weather fits')}',
                                style: AppText.subhead,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Unassign ${j.assignee}',
                    icon: const Icon(Icons.undo_rounded, color: AppColors.text),
                    onPressed: () => unassignWithUndo(context, app, j),
                  ),
                  if (v != null) _chevron,
                ],
              ),
            ),
            );
          }(),
      ],
    );
  }
}
