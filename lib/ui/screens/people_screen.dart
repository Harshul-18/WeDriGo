import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/rules.dart';
import '../../data/control_room.dart';
import '../../data/people.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/task_style.dart';
import '../../l10n/tr.dart';

/// Everyone in the demo: the site managers with their sites, and the
/// technicians with what they do today and next. Opened from the ⋮ menu.
class PeopleScreen extends StatelessWidget {
  const PeopleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final me = app.profile;
    final managers = [
      ...demoManagers,
      if (me != null && me.role == Role.manager && !demoManagers.any((m) => m.name == me.name))
        Person(me.name, me.phone, siteId: app.form.siteId),
    ];
    final technicians = [
      ...demoTechnicians,
      if (me != null && me.role == Role.technician && !demoTechnicians.any((t) => t.name == me.name))
        Person(me.name, me.phone),
    ];
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
          children: [
            BackLink(tr('Back')),
            LargeTitle(tr('People')),
            SectionHeader(trf('Site managers · {0}', [managers.length])),
            InsetCard(children: [
              for (final m in managers)
                _PersonRow(
                  name: m.name,
                  you: m.name == me?.name,
                  line: '${app.siteById(m.siteId).label.split(' (').first} · ${m.phone}',
                ),
            ]),
            SectionHeader(trf('Technicians · {0}', [technicians.length])),
            InsetCard(children: [
              for (final t in technicians) _TechnicianRow(person: t, you: t.name == me?.name),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Today's state of one technician, most urgent first.
enum _TechState {
  attention('Needs attention', AppColors.noGoFill),
  onSite('On site', AppColors.goFill),
  jobToday('Job today', Color(0xFFDBEAFE)), // neutral: orange means "careful"
  free('Free today', AppColors.greyFill);

  final String label;
  final Color color;
  const _TechState(this.label, this.color);
}

class _TechnicianRow extends StatelessWidget {
  final Person person;
  final bool you;
  const _TechnicianRow({required this.person, required this.you});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final today = app.clock.today;
    final CheckIn? active = app.room.activeFor(person.name);
    final attention = app.room.needAttention.any((c) => c.technician == person.name);
    final todays = app.jobsOf(person.name, today).where((j) => j.status != AssignedStatus.done).toList();
    final upcoming = [
      for (final j in app.assigned)
        if (j.assignee == person.name && j.status != AssignedStatus.done && !siteDay(j.start).isBefore(today)) j,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final state = attention
        ? _TechState.attention
        : active != null
            ? _TechState.onSite
            : todays.isNotEmpty
                ? _TechState.jobToday
                : _TechState.free;
    final String line;
    if (active != null) {
      line = trf('{0} · down by {1}', [active.taskLabel, formatClock(active.mustBeDownBy)]);
    } else if (upcoming.isNotEmpty) {
      final j = upcoming.first;
      line = trf('Next: {0}, {1} {2}', [j.taskLabel, formatRelativeDay(siteDay(j.start), today), formatClock(j.start)]);
    } else {
      line = tr('No jobs planned');
    }
    return _PersonRow(
      name: person.name,
      you: you,
      line: line,
      badge: state,
      jobs: upcoming.take(7).toList(),
    );
  }
}

class _PersonRow extends StatelessWidget {
  final String name;
  final bool you;
  final String line;
  final _TechState? badge;
  final List<AssignedJob> jobs;

  const _PersonRow({required this.name, required this.you, required this.line, this.badge, this.jobs = const []});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: AppColors.tabBar,
              child: Text(initialsOf(name),
                  style: AppText.callout.copyWith(fontWeight: FontWeight.w700, color: AppColors.text)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(child: Text(you ? trf('{0} (you)', [name]) : name, style: AppText.headline)),
                    if (badge != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: badge!.color, borderRadius: BorderRadius.circular(6)),
                        child: Text(tr(badge!.label),
                            style: AppText.footnote.copyWith(color: AppColors.text, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Text(line, style: AppText.subhead),
                  if (jobs.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    // The coming jobs as task-coloured chips: what and when.
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final j in jobs)
                        Tooltip(
                          message: '${j.taskLabel}, ${formatDay(j.start)} ${formatSlot(j.start, j.end)}',
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: TaskStyle.of(j.taskId).color,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${formatWeekdayShort(siteDay(j.start))} ${TaskStyle.of(j.taskId, j.taskLabel).code}',
                              style: AppText.footnote.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ]),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}
