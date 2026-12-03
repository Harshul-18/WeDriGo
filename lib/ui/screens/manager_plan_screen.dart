import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/explain.dart' show dayReason;
import '../../core/format.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';
import 'plan_parts.dart';
import 'plan_screen.dart' show FormRow;
import 'result_screen.dart';

/// The manager's Plan tab, built like the technician's: the same form, a
/// card with one verdict per day for the next [managerDays] days, and the
/// best day pinned at the bottom with "Assign this day".
class ManagerPlanScreen extends StatefulWidget {
  const ManagerPlanScreen({super.key});

  @override
  State<ManagerPlanScreen> createState() => _ManagerPlanScreenState();
}

class _ManagerPlanScreenState extends State<ManagerPlanScreen> with AutoCheck<ManagerPlanScreen, WeekResult> {
  @override
  Future<WeekResult> runCheck(AppState app) => app.findBestDays();

  /// "Crane operation · Tue 3 – Sat 7 Feb".
  @override
  String formLabel(AppState app) {
    final first = app.form.day;
    final last = first.add(const Duration(days: managerDays - 1));
    final days = '${formatWeekdayShort(first)} ${first.day} – ${formatDate(last)}';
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
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ResultScreen(result: CheckResult(d.assessment!, week.snapshot), forManager: true),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    watchForm(app);
    final status = _status(app);
    final week = status.isVerdict ? result : null;
    final best = week?.bestDay;
    final note = week == null ? null : sourceNote(week.snapshot);
    final bestJobs = best == null ? const <AssignedJob>[] : app.jobsFor(week!.site.id, week.task.id, best.day);

    return PlanPage(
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
          const SizedBox(height: 16),
          _BestDayCard(
            status: status,
            week: week,
            best: best,
            assignees: [for (final j in bestJobs) j.assignee],
            error: error,
            onRetry: check,
            onOpen: best == null ? null : () => _openDay(best),
          ),
        ],
        if (week != null) ...[
          const SizedBox(height: 12),
          _WeekCard(week: week, best: best, onOpen: _openDay),
        ],
        if (note != null) SectionNote(note),
        if (week?.regionalNote case final regionalNote?) SectionNote(regionalNote),
      ],
      sheet: null,
    );
  }
}

/// The best day for the task, as a plain card: verdict icon, the day and its
/// window, who has it. Tap to open the day (where jobs are assigned).
class _BestDayCard extends StatelessWidget {
  final WorkStatus status;
  final WeekResult? week;
  final DayResult? best;
  final List<String> assignees;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onOpen;

  const _BestDayCard({
    required this.status,
    required this.week,
    required this.best,
    required this.assignees,
    required this.error,
    required this.onRetry,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final String title;
    final String? line;
    switch (status) {
      case WorkStatus.checking:
        title = 'Checking the forecast…';
        line = null;
      case WorkStatus.unknown:
        title = 'Cannot check';
        line = error ?? 'Could not get the forecast.';
      default:
        if (best == null) {
          title = 'No safe day';
          line = 'No ${windowText(week!.task).toLowerCase()} window in $managerDays days';
        } else {
          final slot = best!.assessment!.workSlot!;
          title = 'Best day: ${formatDate(best!.day)}';
          line = formatSlot(slot.start, slot.end);
        }
    }
    return Material(
      key: const ValueKey('best-day'),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        side: const BorderSide(color: AppColors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: status == WorkStatus.unknown ? onRetry : onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(children: [
            if (status == WorkStatus.checking)
              const SizedBox(width: 32, height: 32, child: Padding(padding: EdgeInsets.all(4), child: CircularProgressIndicator(strokeWidth: 3)))
            else
              Icon(status.icon, size: 32, color: status.color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, key: const ValueKey('best-day-title'), style: AppText.title3),
                if (line != null) Text(line, style: AppText.body.copyWith(fontFeatures: tabularFigures)),
                if (assignees.isNotEmpty)
                  Row(children: [
                    const Icon(Icons.person_rounded, size: 16, color: AppColors.text),
                    const SizedBox(width: 4),
                    Flexible(child: Text(assignees.join(', '), style: AppText.subhead.copyWith(color: AppColors.text, fontWeight: FontWeight.w600))),
                  ]),
              ]),
            ),
            if (status == WorkStatus.unknown)
              const Icon(Icons.refresh_rounded, color: AppColors.text)
            else if (onOpen != null)
              const Icon(Icons.chevron_right, color: AppColors.grey, size: 22),
          ]),
        ),
      ),
    );
  }
}

/// One row per day: verdict icon, the day, its work window, and for a day
/// that is not a plain Go the one reason. Tap for the day's details.
class _WeekCard extends StatelessWidget {
  final WeekResult week;
  final DayResult? best;
  final ValueChanged<DayResult> onOpen;

  const _WeekCard({required this.week, required this.best, required this.onOpen});

  @override
  Widget build(BuildContext context) => InsetCard(
        key: const ValueKey('week-card'),
        children: [
          for (final d in week.days)
            _DayRow(
              day: d,
              best: identical(d, best),
              assignees: [for (final j in context.watch<AppState>().jobsFor(week.site.id, week.task.id, d.day)) j.assignee],
              onTap: d.assessment == null ? null : () => onOpen(d),
            ),
        ],
      );
}

class _DayRow extends StatelessWidget {
  final DayResult day;
  final bool best;
  final List<String> assignees;
  final VoidCallback? onTap;

  const _DayRow({required this.day, required this.best, required this.assignees, this.onTap});

  @override
  Widget build(BuildContext context) {
    final a = day.assessment;
    final status = a == null ? WorkStatus.unknown : WorkStatus.of(a);
    final slot = a?.workSlot;
    final window = a == null
        ? 'No forecast data'
        : slot == null
            ? 'No safe window'
            : formatSlot(slot.start, slot.end);
    // Only a day that is not a clean Go needs a reason. An amber Go names
    // the limit it is close to.
    final String? reason;
    if (a == null || status == WorkStatus.go) {
      reason = null;
    } else if (a.decision == Decision.go && a.tightMargins.isNotEmpty) {
      reason = '${a.tightMargins.first.rule.label} close to the limit';
    } else {
      reason = dayReason(a);
    }
    return Material(
      color: best ? status.tint : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(status.icon, size: 26, color: status.color),
              const SizedBox(width: 12),
              SizedBox(
                width: 92,
                child: Text(formatDate(day.day), style: AppText.headline.copyWith(fontFeatures: tabularFigures)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(window, style: AppText.body.copyWith(fontFeatures: tabularFigures)),
                    if (reason != null) Text(reason, style: AppText.subhead),
                    if (assignees.isNotEmpty)
                      Row(children: [
                        const Icon(Icons.person_rounded, size: 16, color: AppColors.text),
                        const SizedBox(width: 4),
                        Flexible(child: Text(assignees.join(', '), style: AppText.subhead.copyWith(color: AppColors.text, fontWeight: FontWeight.w600))),
                      ]),
                  ],
                ),
              ),
              if (onTap != null) const Icon(Icons.chevron_right, color: AppColors.grey, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
