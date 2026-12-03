import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'demo_panel.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import 'plan_screen.dart' show needsText;
import 'result_screen.dart';
import '../../core/i18n.dart';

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
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ResultScreen(result: result, backLabel: 'My jobs')));
    } catch (e) {
      if (mounted) showMessage(context, 'Could not check', describeCheckError(e));
    } finally {
      if (mounted) setState(() => _checking = null);
    }
  }

  String _dayText(DateTime day, DateTime today) =>
      day == today ? t('Today') : (day.difference(today).inDays == 1 ? t('Tomorrow') : formatDateLong(day));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final today = app.clock.today;
    final jobs = [...app.myJobs]..sort((a, b) => a.start.compareTo(b.start));
    final newJobs = [for (final j in jobs) if (j.status == AssignedStatus.isNew) j];
    final upcoming = [for (final j in jobs) if (j.status == AssignedStatus.planned) j];
    final done = [for (final j in jobs.reversed) if (j.status == AssignedStatus.done) j];
    final ownDone = app.myFinishedChecks;
    final site = app.siteById(app.tech.siteId).label;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 16, AppSizes.page, 24),
          children: [
            LargeTitle('My jobs', subtitle: '${app.profile?.crew ?? ''}, $site', onLongPress: () => showDemoPanel(context)),
            if (jobs.isEmpty && ownDone.isEmpty) ...[
              const SizedBox(height: 24),
              Text(t('No jobs yet. Jobs your site manager assigns to your crew appear here.'),
                  style: AppText.subhead),
            ],
            if (newJobs.isNotEmpty) ...[
              const SectionHeader('New from your manager'),
              for (final j in newJobs) ...[
                _NewJobCard(job: j, day: _dayText(siteDay(j.start), today), busy: _checking == j.id, onCheck: () => _check(app, j)),
                const SizedBox(height: 12),
              ],
            ],
            if (upcoming.isNotEmpty) ...[
              const SectionHeader('Upcoming'),
              InsetCard(children: [
                for (final j in upcoming)
                  ListRow(
                    leading: const StatusDot(AppColors.accent),
                    title: j.taskLabel,
                    titleStyle: AppText.headline,
                    detail: t('{day}, from {time}', {'day': _dayText(siteDay(j.start), today), 'time': formatClock(j.start)}) +
                        (j.simulated ? t(' · simulated') : ''),
                    trailing: Text(t('Planned'), style: AppText.headline.copyWith(color: AppColors.accent)),
                    chevron: true,
                    onTap: () => _check(app, j),
                  ),
              ]),
            ],
            if (done.isNotEmpty || ownDone.isNotEmpty) ...[
              const SectionHeader('Done'),
              InsetCard(children: [
                for (final c in ownDone)
                  ListRow(
                    leading: const StatusDot(AppColors.go),
                    title: c.taskLabel,
                    titleStyle: AppText.headline,
                    detail: t('{day}, down safely at {time}', {'day': _dayText(siteDay(c.checkedOutAt!), today), 'time': formatClock(c.checkedOutAt!)}),
                    trailing: Text(t('Done'), style: AppText.headline.copyWith(color: AppColors.grey)),
                  ),
                for (final j in done)
                  ListRow(
                    leading: const StatusDot(AppColors.go),
                    title: j.taskLabel,
                    titleStyle: AppText.headline,
                    detail: t('{day}, down safely at {time}', {'day': _dayText(siteDay(j.doneAt ?? j.end), today), 'time': formatClock(j.doneAt ?? j.end)}) +
                        (j.simulated ? t(' · simulated') : ''),
                    trailing: Text(t('Done'), style: AppText.headline.copyWith(color: AppColors.grey)),
                  ),
              ]),
            ],
            const SectionFooter('Each job is checked against the latest forecast before you start.'),
          ],
        ),
      ),
    );
  }
}

class _NewJobCard extends StatelessWidget {
  final AssignedJob job;
  final String day;
  final bool busy;
  final VoidCallback onCheck;

  const _NewJobCard({required this.job, required this.day, required this.busy, required this.onCheck});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final task = app.rules.tasks[job.taskId];
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(6)),
              child: Text(t('New'),
                  style: TextStyle(fontFamily: 'Inter', fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                t('From {name}, {time}', {'name': job.from, 'time': formatClock(job.assignedAt)}) + (job.simulated ? t(' · simulated') : ''),
                style: AppText.footnote,
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Text(job.taskLabel, style: AppText.title2),
          const SizedBox(height: 4),
          Text(t('{day}, {start} to {end}', {'day': day, 'start': formatClock(job.start), 'end': formatClock(job.end)}), style: AppText.body),
          const SizedBox(height: 2),
          Text(task == null ? '' : needsText(task), style: AppText.subhead),
          const SizedBox(height: 14),
          PillButton('Check this job', style: PillStyle.tinted, busy: busy, onPressed: onCheck),
        ],
      ),
    );
  }
}
