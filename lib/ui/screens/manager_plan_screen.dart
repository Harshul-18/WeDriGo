import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/explain.dart' show dayReason, turnText;
import '../../core/format.dart';
import '../../core/weather.dart' show ForecastSnapshot;
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';
import 'plan_parts.dart';
import 'plan_screen.dart' show FormRow;
import 'assign_sheet.dart';
import 'result_screen.dart';
import '../widgets/verdict.dart';

/// The manager's Plan tab, built like the technician's: the same form, a
/// card with one verdict per day for the next [managerDays] days, and the
/// best day pinned at the bottom with "Assign this day".
class ManagerPlanScreen extends StatefulWidget {
  const ManagerPlanScreen({super.key});

  @override
  State<ManagerPlanScreen> createState() => _ManagerPlanScreenState();
}

class _ManagerPlanScreenState extends State<ManagerPlanScreen>
    with AutoCheck<ManagerPlanScreen, WeekResult> {
  @override
  Future<WeekResult> runCheck(AppState app) => app.findBestDays();

  /// "Crane operation · Tue 3 – Sat 7 Feb".
  @override
  String formLabel(AppState app) {
    final first = app.form.day;
    final last = first.add(const Duration(days: managerDays - 1));
    final days =
        '${formatWeekdayShort(first)} ${first.day} – ${formatDate(last)}';
    final task = app.planTask;
    return task == null ? days : '${task.label} · $days';
  }

  WorkStatus _status(AppState app) {
    if (app.planTask == null) return WorkStatus.none;
    if (busy) return WorkStatus.checking;
    final week = result;
    if (week == null) return WorkStatus.unknown;
    final best = week.bestDay;
    return best == null ? WorkStatus.noGo : WorkStatus.of(best.assessment!);
  }

  Future<void> _pickDay(AppState app) async {
    final f = app.form;
    final day = await pickDay(
      context,
      days: app.pickerDays(app.siteById(f.siteId)),
      selected: f.day,
      today: app.clock.today,
    );
    if (day != null) app.update(() => f.day = day);
  }

  void _openDay(DayResult d) {
    final week = result!;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ResultScreen(
          result: CheckResult(d.assessment!, week.snapshot),
          forManager: true,
          turn: d.turn,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    watchForm(app);
    final status = _status(app);
    final week = status.isVerdict ? result : null;
    final best = week?.bestDay;
    final bestJobs = best == null
        ? const <AssignedJob>[]
        : app.jobsFor(week!.site.id, week.task.id, best.day);
    final bestSlot = best?.assessment?.workSlot;
    final jobsNeedingPartners = app.jobsNeedingSecondTechnician
        .where((job) => job.siteId == app.form.siteId)
        .toList();

    return PlanPage(
      above: [
        for (final job in jobsNeedingPartners) ...[
          _ManagerNoticeCard(
            key: ValueKey('second-technician-request-${job.teamKey}'),
            title: '${job.assignee} needs a second technician',
            detail:
                '${job.taskLabel} at ${job.siteLabel} · ${formatDate(job.start)}. '
                'Add a teammate before work starts.',
            actionLabel: 'Add another technician',
            onAction: () => showAssignSheet(context, null, existingJob: job),
          ),
          const SizedBox(height: 12),
        ],
        for (final r in app.myWeekRequests) ...[
          _ManagerNoticeCard(
            key: ValueKey('week-request-${r.id}'),
            title: '${r.technician} asks you to check the week',
            detail:
                '${r.taskLabel} at ${r.siteLabel} is a No-Go on '
                '${formatDate(r.day)}. Find a day and send ${r.technician} a job.',
            actionLabel: app.openedRequest?.id == r.id
                ? 'Week shown below'
                : 'Check the week',
            actionKey: const ValueKey('check-week-request'),
            onAction: app.openedRequest?.id == r.id
                ? null
                : () => app.openWeekRequest(r),
            onDismiss: () => app.closeWeekRequest(r),
          ),
          const SizedBox(height: 12),
        ],
      ],
      whenRow: FormRow(
        'From',
        trailing: PickerPill(
          key: const ValueKey('from-picker'),
          formatRelativeDay(app.form.day, app.clock.today),
          onTap: () => _pickDay(app),
        ),
      ),
      below: [
        // The answer sits in the page, above the days: the manager plans,
        // so it is a summary, not an alert pinned to the bottom.
        if (status != WorkStatus.none) ...[
          const SizedBox(height: 12),
          if (week != null) _SourceLine(week.snapshot),
          // A thin line while any check runs, even a fast one, so it is clear
          // the answer below is being renewed for the new inputs.
          SizedBox(
            height: 3,
            child: checking
                ? const LinearProgressIndicator(
                    key: ValueKey('week-progress'),
                    minHeight: 3,
                    color: AppColors.text,
                    backgroundColor: AppColors.fill,
                  )
                : null,
          ),
          const SizedBox(height: 8),
          _BestDayCard(
            status: status,
            week: week,
            best: best,
            jobs: bestJobs,
            error: error,
            onRetry: check,
            onOpen: best == null ? null : () => _openDay(best),
            onAssign: bestSlot == null
                ? null
                : (anchor) => showAssignSheet(
                    context,
                    best!.assessment!,
                    turn: best.turn,
                    anchor: anchor,
                  ),
          ),
        ],
        if (week != null)
          // Faded while a new check runs: these rows may be for the old inputs.
          AnimatedOpacity(
            opacity: checking ? 0.45 : 1,
            duration: const Duration(milliseconds: 150),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionHeader(
                  'Next $managerDays days',
                  trailing: IconButton(
                    key: const ValueKey('verdict-help'),
                    tooltip: 'What the verdicts mean',
                    icon: const Icon(
                      Icons.info_outline_rounded,
                      color: AppColors.text,
                    ),
                    onPressed: () => showVerdictHelp(context, manager: true),
                  ),
                ),
                _WeekCard(week: week, best: best, onOpen: _openDay),
                SectionNote(_hoursNote(week)),
                if (week.regionalNote case final regionalNote?)
                  SectionNote(regionalNote),
                const SectionHeader('All tasks, same days'),
                _AllTasksCard(week: week),
              ],
            ),
          ),
      ],
      sheet: null,
    );
  }
}

/// Where the forecast comes from, always shown: live and when, a saved copy
/// and how old, or synthetic test data (a chip, CLAUDE.md §15).
class _SourceLine extends StatelessWidget {
  final ForecastSnapshot snap;
  const _SourceLine(this.snap);

  @override
  Widget build(BuildContext context) {
    final String text;
    final IconData icon;
    if (snap.synthetic) {
      text = 'Test data, not a real forecast';
      icon = Icons.science_outlined;
    } else if (snap.bundled) {
      text = 'Bundled demo forecast, not live';
      icon = Icons.inventory_2_outlined;
    } else if (snap.fromCache) {
      text = 'Offline: saved forecast from ${formatDayTime(snap.fetchedAt)}';
      icon = Icons.cloud_off_rounded;
    } else {
      text = 'Live forecast · loaded ${formatClock(snap.fetchedAt)}';
      icon = Icons.cloud_done_outlined;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          if (snap.synthetic) ...[
            Container(
              key: const ValueKey('synthetic-chip'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.text,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'SYNTHETIC',
                style: AppText.caption.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ] else ...[
            Icon(icon, size: 16, color: AppColors.secondary),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(text, style: AppText.footnote)),
        ],
      ),
    );
  }
}

/// "Times are local site time (CET). Working hours 09:00–18:00." The brief
/// says 08:00–17:00 UTC; this says how that reads on site.
String _hoursNote(WeekResult week) {
  final day = week.days.first.day;
  final start = AppState.workStart(day);
  final zone = toSiteTime(start).timeZoneName;
  return 'Times are local site time ($zone). Working hours '
      '${formatClock(start)}–${formatClock(AppState.workEnd(day))}.';
}

/// One yellow-dot line under a day: the weather turns after the work.
class TurnLine extends StatelessWidget {
  final StepCheck turn;
  const TurnLine(this.turn, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Row(
      children: [
        const StatusDot(AppColors.warning),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            turnText(turn),
            style: AppText.subhead.copyWith(
              color: AppColors.warningText,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

/// How the manager's screens colour a verdict: a Go close to a limit stays
/// green (it is a Go); the word and the reason line say it is close. Orange is
/// for Delay only, so Delay and "Go, but close" never look alike.
WorkStatus _shown(WorkStatus s) => s == WorkStatus.caution ? WorkStatus.go : s;

/// "Max Schulz · not opened yet": who has the job and whether they saw it.
class AssigneeLine extends StatelessWidget {
  final List<AssignedJob> jobs;
  const AssigneeLine(this.jobs, {super.key});

  static String _state(AssignedStatus s) => switch (s) {
    AssignedStatus.isNew => 'not opened yet',
    AssignedStatus.planned => 'seen',
    AssignedStatus.done => 'done',
  };

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(Icons.person_rounded, size: 16, color: AppColors.text),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                for (final (i, j) in jobs.indexed) ...[
                  if (i > 0) const TextSpan(text: ', '),
                  TextSpan(
                    text: j.assignee,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.text,
                    ),
                  ),
                  TextSpan(text: ' · ${_state(j.status)}'),
                ],
              ],
            ),
            style: AppText.subhead,
          ),
        ),
      ],
    ),
  );
}

/// The best day for the task: verdict, the day and its window, weather that
/// turns after it, who has it, and the one action: assign it.
class _BestDayCard extends StatelessWidget {
  final WorkStatus status;
  final WeekResult? week;
  final DayResult? best;
  final List<AssignedJob> jobs;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onOpen;

  /// Gets a context inside the button's [ToastAnchor].
  final ValueChanged<BuildContext>? onAssign;

  const _BestDayCard({
    required this.status,
    required this.week,
    required this.best,
    required this.jobs,
    required this.error,
    required this.onRetry,
    required this.onOpen,
    required this.onAssign,
  });

  @override
  Widget build(BuildContext context) {
    final shown = _shown(status);
    final checked = week?.days.where((d) => d.assessment != null).length ?? 0;
    final partial = week != null && checked < week!.days.length;
    final String title;
    final String? line;
    String? note;
    switch (status) {
      case WorkStatus.checking:
        title = 'Checking the forecast…';
        line = null;
      case WorkStatus.unknown:
        title = 'Cannot check';
        line = error ?? 'Could not get the forecast.';
      default:
        if (checked == 0) {
          title = 'No forecast data';
          line = 'Pick a later From day.';
        } else if (best == null) {
          title = 'No safe day';
          line =
              'No ${windowText(week!.task).toLowerCase()} window on the $checked checked days';
        } else {
          final slot = best!.assessment!.workSlot!;
          title = 'Best day: ${formatDate(best!.day)}';
          line = formatSlot(slot.start, slot.end);
        }
        // Best of what was checked, not of the whole week.
        if (partial && checked > 0) {
          note =
              'Only $checked of ${week!.days.length} days have forecast data.';
        }
    }
    final hasDay = status.isVerdict && best != null;
    return Material(
      key: const ValueKey('best-day'),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        side: const BorderSide(color: AppColors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: status == WorkStatus.unknown ? onRetry : onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  if (status == WorkStatus.checking)
                    const SizedBox(
                      width: 32,
                      height: 32,
                      child: Padding(
                        padding: EdgeInsets.all(4),
                        child: CircularProgressIndicator(strokeWidth: 3),
                      ),
                    )
                  else
                    Icon(shown.icon, size: 32, color: shown.color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          key: const ValueKey('best-day-title'),
                          style: AppText.title3,
                        ),
                        if (line != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (hasDay)
                                  VerdictBadge(best!.assessment!.decision),
                                Text(
                                  line,
                                  style: AppText.body.copyWith(
                                    fontFeatures: tabularFigures,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (hasDay && best!.assessment!.caution)
                          Text(
                            '${best!.assessment!.tightMargins.first.rule.label} close to the limit',
                            style: AppText.subhead,
                          ),
                        if (best?.turn case final turn? when hasDay)
                          TurnLine(turn),
                        if (hasDay && week?.bestWhy != null)
                          Text(week!.bestWhy!, style: AppText.footnote),
                        if (note != null) Text(note, style: AppText.subhead),
                        if (jobs.isNotEmpty && hasDay) AssigneeLine(jobs),
                      ],
                    ),
                  ),
                  if (status == WorkStatus.unknown)
                    const Icon(Icons.refresh_rounded, color: AppColors.text)
                  else if (onOpen != null)
                    const Icon(
                      Icons.chevron_right,
                      color: AppColors.grey,
                      size: 22,
                    ),
                ],
              ),
            ),
          ),
          if (status == WorkStatus.unknown)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: PillButton(
                'Try again',
                key: const ValueKey('retry-week'),
                style: PillStyle.tinted,
                onPressed: onRetry,
              ),
            )
          else if (hasDay && onAssign != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: ToastAnchor(
                child: Builder(
                  builder: (anchor) => PillButton(
                    'Assign ${formatDate(best!.day)}',
                    key: const ValueKey('assign-best-day'),
                    onPressed: () => onAssign!(anchor),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One row per day: verdict, the day, its work window, and for a day that is
/// not a plain Go the one reason. Tap for the day's details.
class _WeekCard extends StatelessWidget {
  final WeekResult week;
  final DayResult? best;
  final ValueChanged<DayResult> onOpen;

  const _WeekCard({
    required this.week,
    required this.best,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return InsetCard(
      key: const ValueKey('week-card'),
      children: [
        for (final d in week.days)
          _DayRow(
            day: d,
            best: identical(d, best),
            jobs: app.jobsFor(week.site.id, week.task.id, d.day),
            onTap: d.assessment == null ? null : () => onOpen(d),
          ),
      ],
    );
  }
}

class _DayRow extends StatelessWidget {
  final DayResult day;
  final bool best;
  final List<AssignedJob> jobs;
  final VoidCallback? onTap;

  const _DayRow({
    required this.day,
    required this.best,
    required this.jobs,
    this.onTap,
  });

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final a = day.assessment;
    final status = _shown(a == null ? WorkStatus.unknown : WorkStatus.of(a));
    final slot = a?.workSlot;
    final window = a == null
        ? 'No forecast data'
        : slot == null
        ? 'No safe window'
        : formatSlot(slot.start, slot.end);
    // Only a day that is not a clean Go needs a reason. A Go close to a limit
    // names the limit.
    final String? reason;
    if (a == null || (a.decision == Decision.go && !a.caution)) {
      reason = null;
    } else if (a.decision == Decision.go) {
      reason = '${a.tightMargins.first.rule.label} close to the limit';
    } else {
      reason = dayReason(a);
    }
    final d = day.day;
    final dateLabel = formatDate(d);
    return Semantics(
      label: '$dateLabel${best ? ', best day' : ''}',
      child: Material(
        color: best ? status.tint.withValues(alpha: 0.45) : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(status.icon, size: 26, color: status.color),
                ),
                const SizedBox(width: 12),
                // Weekday over date: never wraps, lines up down the card.
                SizedBox(
                  width: 56,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_weekdays[d.weekday - 1], style: AppText.headline),
                      Text(
                        formatDate(d).substring(4),
                        style: AppText.subhead.copyWith(
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          VerdictBadge(a?.decision),
                          Text(
                            window,
                            style: AppText.body.copyWith(
                              fontFeatures: tabularFigures,
                            ),
                          ),
                        ],
                      ),
                      if (reason != null) Text(reason, style: AppText.subhead),
                      if (day.turn case final turn?) TurnLine(turn),
                      if (jobs.isNotEmpty) AssigneeLine(jobs),
                    ],
                  ),
                ),
                if (onTap != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.chevron_right,
                      color: AppColors.grey,
                      size: 22,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every task the manager can check, on the same days, from the same
/// forecast: one row of verdict icons per task. Tap a row to show that task
/// above. Worked out on the phone from the forecast already loaded.
class _AllTasksCard extends StatelessWidget {
  final WeekResult week;
  const _AllTasksCard({required this.week});

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final days = [for (final d in week.days) d.day];
    Widget cells(List<Widget> children) => Row(
      children: [
        for (final c in children) SizedBox(width: 38, child: Center(child: c)),
      ],
    );
    return InsetCard(
      key: const ValueKey('all-tasks'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 2),
          child: Row(
            children: [
              const Expanded(child: SizedBox()),
              cells([
                for (final d in days)
                  Text(_weekdays[d.weekday - 1], style: AppText.footnote),
              ]),
            ],
          ),
        ),
        for (final t in app.planTasks)
          () {
            final verdicts = [
              for (final d in days)
                app.assessDay(week.snapshot, week.site, t, d),
            ];
            final selected = t.id == week.task.id;
            return Semantics(
              selected: selected,
              label:
                  '${t.label}: ${[for (final (i, a) in verdicts.indexed) '${_weekdays[days[i].weekday - 1]} ${a?.decision.label ?? 'no data'}'].join(', ')}',
              child: Material(
                color: selected ? AppColors.accentTint : Colors.transparent,
                child: InkWell(
                  onTap: selected ? null : () => app.chooseTask(t.id),
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              t.label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.subhead.copyWith(
                                color: AppColors.text,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          cells([
                            for (final a in verdicts)
                              () {
                                final st = _shown(
                                  a == null
                                      ? WorkStatus.unknown
                                      : WorkStatus.of(a),
                                );
                                return Icon(st.icon, size: 22, color: st.color);
                              }(),
                          ]),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }(),
      ],
    );
  }
}

/// A manager notice, shown above the Plan form.
class _ManagerNoticeCard extends StatelessWidget {
  final String title;
  final String detail;
  final String actionLabel;
  final Key? actionKey;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  const _ManagerNoticeCard({
    super.key,
    required this.title,
    required this.detail,
    required this.actionLabel,
    this.actionKey,
    required this.onAction,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.accent, width: 1.5),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_active_rounded,
                size: 22,
                color: AppColors.text,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: AppText.headline)),
            ],
          ),
          const SizedBox(height: 4),
          Text(detail, style: AppText.subhead),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  actionLabel,
                  key: actionKey,
                  style: onAction == null ? PillStyle.tinted : PillStyle.filled,
                  onPressed: onAction,
                ),
              ),
              if (onDismiss != null) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: onDismiss,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.secondary,
                    textStyle: AppText.headline,
                  ),
                  child: const Text('Dismiss'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
