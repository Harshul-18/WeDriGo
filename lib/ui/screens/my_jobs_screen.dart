import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/calendar_export.dart';
import '../../core/format.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'demo_panel.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../platform/save_file.dart';
import 'plan_screen.dart' show needsText;
import 'result_screen.dart';

/// The technician's jobs: new ones from the manager, upcoming, done.
class MyJobsScreen extends StatefulWidget {
  const MyJobsScreen({super.key});

  @override
  State<MyJobsScreen> createState() => _MyJobsScreenState();
}

class _MyJobsScreenState extends State<MyJobsScreen> {
  String? _checking;

  Future<void> _check(AppState app, AssignedJob job) async {
    setState(() => _checking = job.id);
    try {
      final result = await app.checkJob(job);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ResultScreen(result: result, backLabel: 'My jobs'),
        ),
      );
      if (!app.hasTwoTechnicians(job.id)) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _SecondTechnicianDialog(app: app, job: job),
        );
        if (!mounted) return;
      }
    } catch (e) {
      if (mounted)
        showMessage(context, 'Could not check', describeCheckError(e));
    } finally {
      if (mounted) setState(() => _checking = null);
    }
  }

  /// Every job still to do (new and upcoming) as one calendar file.
  Future<void> _exportAll(AppState app, List<AssignedJob> jobs) async {
    final events = <IcsEvent>[
      for (final j in jobs)
        () {
          final site = app.siteById(j.siteId);
          final team = [
            for (final m in app.activeTeamFor(j))
              if (m.id != j.id) m.assignee,
          ];
          return (
            uid: '${j.id}@wedrigo',
            start: j.start,
            end: j.end,
            summary: j.taskLabel,
            location: j.siteLabel,
            geo: (lat: site.lat, lon: site.lon),
            description: [
              'Work slot: ${formatDayTime(j.start)}–${formatClock(j.end)} (local time at the site)',
              'From: ${j.from}',
              if (team.isNotEmpty) 'With: ${team.join(', ')}',
              'Check the job in WeDriGo before you start: the forecast can change.',
            ].join('\n'),
          );
        }(),
    ];
    final ok = await saveTextFile(
      'wedrigo-my-jobs.ics',
      buildIcsCalendar(events, now: app.clock.now),
      'text/calendar',
    );
    if (!mounted) return;
    showToast(
      context,
      ok
          ? 'Calendar file saved with ${events.length} job${events.length == 1 ? '' : 's'}.'
          : 'Could not save the calendar file.',
    );
  }

  String _dayText(DateTime day, DateTime today) => day == today
      ? 'Today'
      : (day.difference(today).inDays == 1 ? 'Tomorrow' : formatDateLong(day));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final today = app.clock.today;
    final jobs = [...app.myJobs]..sort((a, b) => a.start.compareTo(b.start));
    final newJobs = [
      for (final j in jobs)
        if (j.status == AssignedStatus.isNew) j,
    ];
    final upcoming = [
      for (final j in jobs)
        if (j.status == AssignedStatus.planned) j,
    ];
    final done = [
      for (final j in jobs.reversed)
        if (j.status == AssignedStatus.done) j,
    ];
    final ownDone = app.myFinishedChecks;
    final site = app.siteById(app.form.siteId).label;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSizes.page,
            16,
            AppSizes.page,
            24,
          ),
          children: [
            LargeTitle(
              'My jobs',
              subtitle: '${app.profile?.name ?? ''}, $site',
              onLongPress: () => showDemoPanel(context),
            ),
            if (jobs.isEmpty && ownDone.isEmpty) ...[
              const SizedBox(height: 24),
              const Text(
                'No jobs yet. Jobs your site manager assigns to you appear here.',
                style: AppText.subhead,
              ),
            ],
            if (newJobs.isNotEmpty) ...[
              const SectionHeader('New from your manager'),
              for (final j in newJobs) ...[
                _NewJobCard(
                  job: j,
                  day: _dayText(siteDay(j.start), today),
                  busy: _checking == j.id,
                  onCheck: () => _check(app, j),
                ),
                const SizedBox(height: 12),
              ],
            ],
            if (upcoming.isNotEmpty) ...[
              const SectionHeader('Upcoming'),
              InsetCard(
                children: [
                  for (final j in upcoming)
                    ListRow(
                      leading: const StatusDot(AppColors.accent),
                      title: j.taskLabel,
                      titleStyle: AppText.headline,
                      detail:
                          '${_dayText(siteDay(j.start), today)}, from ${formatClock(j.start)}'
                          '${j.simulated ? ' · simulated' : ''}',
                      trailing: Text(
                        'Planned',
                        style: AppText.headline.copyWith(
                          color: AppColors.accent,
                        ),
                      ),
                      chevron: true,
                      onTap: () => _check(app, j),
                    ),
                ],
              ),
            ],
            if (done.isNotEmpty || ownDone.isNotEmpty) ...[
              const SectionHeader('Done'),
              InsetCard(
                children: [
                  for (final c in ownDone)
                    ListRow(
                      leading: const StatusDot(AppColors.go),
                      title: c.taskLabel,
                      titleStyle: AppText.headline,
                      detail:
                          '${_dayText(siteDay(c.checkedOutAt!), today)}, down safely at ${formatClock(c.checkedOutAt!)}',
                      trailing: Text(
                        'Done',
                        style: AppText.headline.copyWith(color: AppColors.grey),
                      ),
                    ),
                  for (final j in done)
                    ListRow(
                      leading: const StatusDot(AppColors.go),
                      title: j.taskLabel,
                      titleStyle: AppText.headline,
                      detail:
                          '${_dayText(siteDay(j.doneAt ?? j.end), today)}, down safely at '
                          '${formatClock(j.doneAt ?? j.end)}${j.simulated ? ' · simulated' : ''}',
                      trailing: Text(
                        'Done',
                        style: AppText.headline.copyWith(color: AppColors.grey),
                      ),
                    ),
                ],
              ),
            ],
            const SectionFooter(
              'Each job is checked against the latest forecast before you start.',
            ),
            if (newJobs.isNotEmpty || upcoming.isNotEmpty) ...[
              const SizedBox(height: 16),
              PillButton(
                'Add all jobs to calendar',
                key: const ValueKey('export-all-jobs'),
                style: PillStyle.tinted,
                onPressed: () => _exportAll(app, [...newJobs, ...upcoming]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SecondTechnicianDialog extends StatefulWidget {
  final AppState app;
  final AssignedJob job;

  const _SecondTechnicianDialog({required this.app, required this.job});

  @override
  State<_SecondTechnicianDialog> createState() =>
      _SecondTechnicianDialogState();
}

class _SecondTechnicianDialogState extends State<_SecondTechnicianDialog> {
  bool _dismissScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.app.addListener(_dismissWhenPaired);
  }

  @override
  void dispose() {
    widget.app.removeListener(_dismissWhenPaired);
    super.dispose();
  }

  void _dismissWhenPaired() {
    if (_dismissScheduled || !widget.app.hasTwoTechnicians(widget.job.id))
      return;
    _dismissScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('second-technician-dialog'),
    backgroundColor: AppColors.card,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppSizes.cardRadius),
    ),
    icon: const Icon(
      Icons.group_add_rounded,
      color: AppColors.staffingText,
      size: 32,
    ),
    title: Text(
      'A second technician is needed',
      style: AppText.headline.copyWith(color: AppColors.staffingText),
    ),
    content: const Text(
      'Your manager needs to assign another technician to this job before you can start.',
      style: AppText.body,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(
          'Continue',
          style: AppText.headline.copyWith(color: AppColors.accent),
        ),
      ),
    ],
  );
}

class _NewJobCard extends StatelessWidget {
  final AssignedJob job;
  final String day;
  final bool busy;
  final VoidCallback onCheck;

  const _NewJobCard({
    required this.job,
    required this.day,
    required this.busy,
    required this.onCheck,
  });

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final task = app.rules.tasks[job.taskId];
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'New',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'From ${job.from}, ${formatClock(job.assignedAt)}${job.simulated ? ' · simulated' : ''}',
                  style: AppText.footnote,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(job.taskLabel, style: AppText.title2),
          const SizedBox(height: 4),
          Text(
            '$day, ${formatClock(job.start)} to ${formatClock(job.end)}',
            style: AppText.body,
          ),
          const SizedBox(height: 2),
          Text(task == null ? '' : needsText(task), style: AppText.subhead),
          const SizedBox(height: 14),
          PillButton(
            'Check this job',
            style: PillStyle.tinted,
            busy: busy,
            onPressed: onCheck,
          ),
        ],
      ),
    );
  }
}
