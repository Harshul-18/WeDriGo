// The manager's week planner: "Jobs this week" (input) and "This week's
// schedule" (calendar or list). The schedule comes from the deterministic
// scheduler in core/week_planner.dart; the AI only helps type the job list.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_tasks.dart';
import '../../ai/voice.dart';
import '../../core/config.dart';
import '../../core/engine.dart';
import '../../core/format.dart';
import '../../core/i18n.dart';
import '../../core/rules.dart';
import '../../core/week_planner.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/segmented_control.dart';
import '../widgets/sheets.dart';
import 'result_screen.dart';

/// One colour per technician, in the order of the planner's list.
const _technicianColors = [Color(0xFF0088FF), Color(0xFFAF52DE), Color(0xFF30B0C7), Color(0xFFFF9500)];

Color technicianColor(String name, List<String> all) {
  final i = all.indexOf(name);
  return _technicianColors[(i < 0 ? 0 : i) % _technicianColors.length];
}

/// "Blade repl." style short task names for calendar blocks.
String shortTask(TaskRule t) => switch (t.id) {
  'blade_replacement' => 'Blade replace',
  'blade_delamination_repair' => 'Blade repair',
  'tower_inspection' => 'Tower insp.',
  'crane_operation' => 'Crane',
  'major_corrective_maintenance' => 'Major maint.',
  _ => t.name,
};

// ------------------------------------------------------------ Jobs this week

/// "Forecast: Suderdeich, Schonwohld" for the 5 days from [day]. The
/// organisers' data has fixed dates, so other sites show "No data".
String _forecastNote(AppState app, DateTime day) {
  final sites = app.sitesWithForecast(day);
  if (sites.isEmpty) return 'No forecast for any site';
  if (sites.length == app.rules.sites.length) return 'Forecast for all ${sites.length} sites';
  return 'Forecast only for ${sites.map((s) => s.label).join(', ')}';
}

class WeekJobsScreen extends StatefulWidget {
  const WeekJobsScreen({super.key});

  @override
  State<WeekJobsScreen> createState() => _WeekJobsScreenState();
}

class _WeekJobsScreenState extends State<WeekJobsScreen> {
  final _text = TextEditingController();
  final _mic = VoiceInput();
  bool _recording = false;
  bool _reading = false;
  bool _planning = false;

  @override
  void dispose() {
    _mic.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _toggleMic(AppState app) async {
    if (_recording) {
      final pcm = await _mic.stopRecording();
      setState(() => _recording = false);
      final text = await app.ai.transcribe(pcm);
      await app.ai.unload();
      if (text != null) {
        _text.text = text;
        await _understand(app);
      } else if (mounted) {
        showToast(context, 'Nothing heard. Try again or type.');
      }
      return;
    }
    if (!await VoiceInput.askPermission(context)) return;
    final ok = await _mic.startRecording(onLimit: () => _toggleMic(app));
    if (mounted) setState(() => _recording = ok);
  }

  Future<void> _understand(AppState app) async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    setState(() => _reading = true);
    final jobs = await jobsFromText(text, app.rules, app.clock.today, app.ai);
    await app.ai.unload();
    var added = 0;
    for (final j in jobs) {
      for (var i = 0; i < j.count; i++) {
        app.addWeekJob(app.rules.tasks[j.taskId]!, app.siteById(j.siteId), earliest: j.earliest, deadline: j.deadline);
        added++;
      }
    }
    if (!mounted) return;
    setState(() => _reading = false);
    showToast(context, added == 0 ? 'No jobs understood. Add them with + Add job.' : 'Added $added jobs. Check them below.');
    if (added > 0) _text.clear();
  }

  Future<void> _makeSchedule(AppState app) async {
    setState(() => _planning = true);
    await app.makeSchedule();
    if (!mounted) return;
    setState(() => _planning = false);
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeekScheduleScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final from = app.weekFrom;
    final last = from.add(const Duration(days: plannerDays - 1));
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 16),
                children: [
                  const BackLink('Plan'),
                  const LargeTitle('Jobs this week', subtitle: '$plannerDays days · Working hours $workingHoursText'),
                  InsetCard(
                    children: [
                      ListRow(
                        title: 'From',
                        value: '${formatDate(from)} – ${formatDate(last)}',
                        chevron: true,
                        onTap: () async {
                          // The demo week (forecast for all four sites) is always first.
                          final days = [
                            plannerDemoWeek,
                            for (var i = -7; i < 21; i++)
                              if (from.add(Duration(days: i)) != plannerDemoWeek) from.add(Duration(days: i)),
                          ];
                          final d = await pickDay(context, days: days, selected: from, today: app.clock.today,
                              note: (day) => _forecastNote(app, day));
                          if (d != null) app.setWeekFrom(d);
                        },
                      ),
                    ],
                  ),
                  SectionFooter('The plan covers $plannerDays days from this day. ${_forecastNote(app, from)}.'),
                  SectionHeader(app.ai.available ? 'Say or type the jobs' : 'Type the jobs'),
                  InsetCard(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _text,
                                minLines: 1,
                                maxLines: 3,
                                style: AppText.body,
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  hintText: _recording
                                      ? 'Listening…'
                                      : 'Blade replacement at Natenstedt, two tower inspections at Leiferde',
                                  hintStyle: AppText.body.copyWith(color: AppColors.secondary),
                                ),
                              ),
                            ),
                            if (app.ai.available)
                              IconButton(
                                tooltip: _recording ? 'Stop' : 'Speak',
                                icon: Icon(
                                  _recording ? Icons.stop_circle : Icons.mic,
                                  color: _recording ? AppColors.noGo : AppColors.accent,
                                ),
                                onPressed: () => _toggleMic(app),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _reading
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : TextLink('Understand', onTap: () => _understand(app)),
                    ),
                  ),
                  SectionHeader('Jobs (${app.weekJobs.length})'),
                  InsetCard(
                    children: [
                      for (final j in app.weekJobs)
                        ListRow(
                          title: '${j.task.label} · ${j.site.label}',
                          detail: [
                            formatDuration(j.length),
                            if (j.earliest != null) 'from ${formatDate(j.earliest!)}',
                            if (j.deadline != null) 'by ${formatDate(j.deadline!)}',
                            ?j.note,
                          ].join(' · '),
                          trailing: IconButton(
                            tooltip: t('Remove'),
                            icon: const Icon(Icons.remove_circle_outline, color: AppColors.noGo),
                            onPressed: () => app.removeWeekJob(j),
                          ),
                        ),
                      ListRow(
                        title: '+ Add job',
                        titleStyle: AppText.body.copyWith(color: AppColors.accent),
                        onTap: () => showAddJobSheet(context),
                      ),
                    ],
                  ),
                  const SectionFooter('Site access is checked every day for each site and shown on the calendar.'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
              child: PillButton('Make schedule', busy: _planning, onPressed: app.weekJobs.isEmpty ? null : () => _makeSchedule(app)),
            ),
          ],
        ),
      ),
    );
  }
}

/// "+ Add job": a task, a site, and optional first day and deadline.
Future<void> showAddJobSheet(BuildContext context) => showAppSheet<void>(context, tall: true, (_) => const _AddJob());

class _AddJob extends StatefulWidget {
  const _AddJob();

  @override
  State<_AddJob> createState() => _AddJobState();
}

class _AddJobState extends State<_AddJob> {
  String? _task;
  String? _site;
  DateTime? _earliest;
  DateTime? _deadline;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final days = [for (var i = 0; i < plannerDays; i++) app.weekFrom.add(Duration(days: i))];
    Future<DateTime?> pick(DateTime? current) => pickDay(context, days: days, selected: current ?? days.first, today: app.clock.today);
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 16),
      children: [
        SheetHeader(
          'Add job',
          actionLabel: 'Add',
          onAction: _task == null || _site == null
              ? null
              : () {
                  app.addWeekJob(app.rules.tasks[_task]!, app.siteById(_site!), earliest: _earliest, deadline: _deadline);
                  Navigator.of(context).pop();
                },
        ),
        const SectionHeader('Task'),
        InsetCard(
          children: [
            for (final t in app.plannableTasks)
              ListRow(title: t.label, detail: formatDuration(t.window!), checked: t.id == _task, onTap: () => setState(() => _task = t.id)),
          ],
        ),
        const SectionHeader('Site'),
        InsetCard(
          children: [
            for (final s in app.rules.sites.values)
              ListRow(title: s.label, checked: s.id == _site, onTap: () => setState(() => _site = s.id)),
          ],
        ),
        const SectionHeader('Optional'),
        InsetCard(
          children: [
            ListRow(
              title: 'Earliest day',
              value: _earliest == null ? 'Any' : formatDate(_earliest!),
              chevron: true,
              onTap: () async {
                final d = await pick(_earliest);
                setState(() => _earliest = d);
              },
            ),
            ListRow(
              title: 'Deadline',
              value: _deadline == null ? 'End of week' : formatDate(_deadline!),
              chevron: true,
              onTap: () async {
                final d = await pick(_deadline);
                setState(() => _deadline = d);
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        PillButton(
          'Add job',
          onPressed: _task == null || _site == null
              ? null
              : () {
                  app.addWeekJob(app.rules.tasks[_task]!, app.siteById(_site!), earliest: _earliest, deadline: _deadline);
                  Navigator.of(context).pop();
                },
        ),
      ],
    );
  }
}

// ------------------------------------------------------- This week's schedule

enum _View { calendar, list }

class WeekScheduleScreen extends StatefulWidget {
  const WeekScheduleScreen({super.key});

  @override
  State<WeekScheduleScreen> createState() => _WeekScheduleScreenState();
}

class _WeekScheduleScreenState extends State<WeekScheduleScreen> {
  _View _view = _View.calendar;
  bool _busy = false;

  /// "6 of 7 jobs scheduled. Hours: Max Schulz 12 h, ... 1 job couldn't fit."
  String _summary(WeekPlan plan, AppState app) {
    final total = plan.placed.length + plan.unplaced.length;
    final hours = plan.technicianHours;
    final hoursText = [for (final c in app.technicians) '${c.name} ${formatDuration(hours[c.name] ?? Duration.zero)}'].join(', ');
    final missed = plan.unplaced.length;
    return '${plan.placed.length} of $total jobs scheduled. Hours: $hoursText.'
        '${missed == 0 ? '' : ' $missed job${missed == 1 ? '' : 's'} couldn\'t fit.'}';
  }

  Future<void> _openJob(AppState app, PlacedJob p) async {
    final r = app.resultFor(p);
    if (r == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ResultScreen(
          result: r,
          forManager: true,
          backLabel: 'Schedule',
          actions: Column(
            children: [
              PillButton(
                'Change technician (${p.technician})',
                onPressed: () async {
                  final free = app.freeTechniciansFor(p);
                  final picked = await showAppSheet<String>(
                    context,
                    (context) => Padding(
                      padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SheetHeader('Change technician'),
                          if (free.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(t('No other technician is free at this time.'), style: AppText.subhead),
                            )
                          else
                            InsetCard(
                              children: [
                                for (final c in free)
                                  ListRow(
                                    leading: StatusDot(technicianColor(c, [for (final t in app.technicians) t.name])),
                                    title: c,
                                    onTap: () => Navigator.of(context).pop(c),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                  if (picked != null) {
                    app.changeTechnician(p, picked);
                    if (context.mounted) Navigator.of(context).pop();
                  }
                },
              ),
              PillButton(
                'Remove',
                style: PillStyle.plain,
                color: AppColors.noGo,
                onPressed: () {
                  app.removePlaced(p);
                  Navigator.of(context).pop();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final plan = app.weekPlan;
    if (plan == null) return const Scaffold(body: SizedBox());
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 16),
                children: [
                  const BackLink('Jobs'),
                  LargeTitle(
                    "This week's schedule",
                    subtitle: '${formatDate(plan.fromDay)} – ${formatDate(plan.dayList.last)} · Times in UTC',
                  ),
                  SegmentedControl<_View>(
                    values: _View.values,
                    label: (v) => v == _View.calendar ? 'Calendar' : 'List',
                    selected: _view,
                    onChanged: (v) => setState(() => _view = v),
                  ),
                  const SizedBox(height: 12),
                  InsetCard(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(_summary(plan, app), style: AppText.callout),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_view == _View.calendar)
                    _Calendar(plan: plan, onTap: (p) => _openJob(app, p))
                  else
                    _ListView(plan: plan, onTap: (p) => _openJob(app, p)),
                  if (plan.unplaced.isNotEmpty) ...[
                    const SectionHeader('Not scheduled'),
                    InsetCard(
                      children: [
                        for (final u in plan.unplaced)
                          ListRow(
                            leading: const StatusDot(AppColors.noGo),
                            title: '${u.job.task.label} · ${u.job.site.label}',
                            detail: u.reason,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
              child: Column(
                children: [
                  PillButton(
                    'Assign all',
                    onPressed: plan.placed.isEmpty
                        ? null
                        : () async {
                            final n = await app.assignAll();
                            if (context.mounted) showToast(context, '$n jobs sent to the technicians\' My jobs.');
                          },
                  ),
                  PillButton(
                    'Re-plan',
                    style: PillStyle.plain,
                    busy: _busy,
                    onPressed: () async {
                      // Plans again from "Jobs this week" with the latest forecast and
                      // technician days off. Undoes manual technician changes and removals.
                      setState(() => _busy = true);
                      final before = _summary(plan, app);
                      final now = await app.makeSchedule();
                      if (!mounted || !context.mounted) return;
                      setState(() => _busy = false);
                      final after = _summary(now, app);
                      showToast(context, after == before ? 'Planned again: no change. ${now.placed.length} jobs scheduled.' : 'Planned again. $after');
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The week as a grid: a fixed 08:00–17:00 UTC axis on the left, five day
/// columns of 130 px that scroll sideways, a block per scheduled job.
class _Calendar extends StatelessWidget {
  final WeekPlan plan;
  final ValueChanged<PlacedJob> onTap;

  const _Calendar({required this.plan, required this.onTap});

  static const _hourHeight = 52.0;
  static const _columnWidth = 150.0;
  static const _hours = (workEndMinutes - workStartMinutes) / 60;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final sites = plan.access.keys.toList();
    final gridHeight = _hourHeight * _hours;
    final headerHeight = 26.0 + 17.0 * sites.length + 22;
    // One lane per technician, so jobs at the same time sit side by side.
    final lanes = [for (final c in app.technicians) c.name];
    final laneWidth = (_columnWidth - 6) / lanes.length;

    double top(DateTime t) => (siteMinutes(t) - workStartMinutes) / 60 * _hourHeight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Legend.
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final c in app.technicians)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusDot(technicianColor(c.name, [for (final t in app.technicians) t.name])),
                  const SizedBox(width: 4),
                  Text(c.name, style: AppText.caption),
                ],
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(t('✓ site access OK · ✗ no site access'), style: AppText.caption),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Fixed time axis.
              SizedBox(
                width: 40,
                child: Column(
                  children: [
                    SizedBox(height: headerHeight),
                    SizedBox(
                      height: gridHeight,
                      child: Stack(
                        children: [
                          for (var h = 0; h <= _hours; h++)
                            Positioned(
                              top: h == 0 ? 0 : h * _hourHeight - 7,
                              left: 0,
                              child: Text(formatMinutes(workStartMinutes + h * 60), style: AppText.caption.copyWith(fontSize: 10)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final day in plan.dayList)
                        SizedBox(
                          width: _columnWidth,
                          child: Column(
                            children: [
                              // Day header: date, site access per site, weather.
                              SizedBox(
                                height: headerHeight,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(formatDate(day), style: AppText.headline.copyWith(fontSize: 14)),
                                    for (final s in sites) _AccessChip(site: app.siteById(s).label, decision: plan.access[s]![day]),
                                    Text(
                                      weatherSummary([for (final s in sites) ...?app.weekForecasts[s]?.rows], day),
                                      style: AppText.caption,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                height: gridHeight,
                                child: Stack(
                                  children: [
                                    for (var h = 0; h <= _hours; h++)
                                      Positioned(
                                        top: h * _hourHeight,
                                        left: 0,
                                        right: 0,
                                        child: Container(height: 0.5, color: AppColors.separator),
                                      ),
                                    for (final p in plan.placed)
                                      if (p.day == day)
                                        Positioned(
                                          top: top(p.slot.start),
                                          height: top(p.slot.end) - top(p.slot.start) - 2,
                                          left: 2 + laneWidth * lanes.indexOf(p.technician).clamp(0, lanes.length - 1),
                                          width: laneWidth - 2,
                                          child: GestureDetector(
                                            onTap: () => onTap(p),
                                            child: Container(
                                              padding: const EdgeInsets.fromLTRB(4, 3, 2, 3),
                                              decoration: BoxDecoration(
                                                color: technicianColor(p.technician, [for (final t in app.technicians) t.name]).withValues(alpha: 0.18),
                                                border: Border(left: BorderSide(color: technicianColor(p.technician, [for (final t in app.technicians) t.name]), width: 3)),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '${shortTask(p.job.task)}\n${p.job.site.label}',
                                                style: AppText.caption.copyWith(color: AppColors.text, fontSize: 10, height: 1.2),
                                                overflow: TextOverflow.clip,
                                              ),
                                            ),
                                          ),
                                        ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccessChip extends StatelessWidget {
  final String site;
  final Decision? decision;

  const _AccessChip({required this.site, required this.decision});

  @override
  Widget build(BuildContext context) {
    final ok = decision == Decision.go;
    final color = decision == null ? AppColors.grey : (ok ? AppColors.go : AppColors.noGo);
    // "✓ Natenstedt" = site access OK that day, "✗" = no access.
    final mark = decision == null ? '?' : (ok ? '✓' : '✗');
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Text(
        '$mark $site',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.caption.copyWith(color: color, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// The same schedule grouped by day, in list cards.
class _ListView extends StatelessWidget {
  final WeekPlan plan;
  final ValueChanged<PlacedJob> onTap;

  const _ListView({required this.plan, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final day in plan.dayList) ...[
          SectionHeader(formatDateLong(day)),
          InsetCard(
            children: [
              for (final s in plan.access.keys)
                ListRow(
                  leading: StatusDot(switch (plan.access[s]![day]) {
                    Decision.go => AppColors.go,
                    null => AppColors.grey,
                    _ => AppColors.noGo,
                  }),
                  title: 'Site access · ${app.siteById(s).label}',
                  value: switch (plan.access[s]![day]) {
                    Decision.go => 'Go',
                    null => 'No data',
                    _ => 'No-Go',
                  },
                ),
              for (final p in plan.placed)
                if (p.day == day)
                  ListRow(
                    leading: StatusDot(technicianColor(p.technician, [for (final t in app.technicians) t.name])),
                    title: '${p.job.task.label} · ${p.job.site.label}',
                    detail: '${formatSlot(p.slot.start, p.slot.end)} · ${p.technician}',
                    chevron: true,
                    onTap: () => onTap(p),
                  ),
            ],
          ),
        ],
      ],
    );
  }
}
