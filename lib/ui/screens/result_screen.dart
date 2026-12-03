import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/interfaces.dart';
import '../../core/engine.dart';
import '../../core/explain.dart' show describeRegionWarning, describeStep;
import '../../core/format.dart';
import '../../core/reason_rows.dart';
import '../../core/weather.dart' show WeatherRow;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/timeline_bar.dart';
import '../widgets/verdict.dart';
import 'assign_sheet.dart';
import 'plan_parts.dart' show sourceNote;

/// Writes the "Why" text. Rule-based for now; an AI version can replace it.
const ExplanationProvider explanations = RuleExplanation();

/// Go, Delay or No-Go in the "Banner" layout: a big coloured header with
/// the verdict and window, the reason, and a timeline.
///
/// The technician sees "Start task"; the manager (day detail) sees
/// "Assign to a technician".
class ResultScreen extends StatefulWidget {
  final CheckResult result;
  final bool forManager;
  final String backLabel;

  const ResultScreen({super.key, required this.result, this.forManager = false, this.backLabel = 'Plan'});

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  final _volume = VolumeButtonHold();
  bool _starting = false;
  bool _rechecking = false;

  Assessment get a => widget.result.assessment;

  bool get _canStart => !widget.forManager && a.decision != Decision.noGo;

  @override
  void initState() {
    super.initState();
    // Hands busy: hold a volume button to start.
    if (_canStart) _volume.start(_start);
  }

  @override
  void dispose() {
    _volume.stop();
    super.dispose();
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    final app = context.read<AppState>();
    await app.startTask(widget.result);
    if (!mounted) return;
    // The root now shows the active task screen.
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  }

  /// Checks again at the suggested time and shows that result instead.
  Future<void> _useSuggestion() async {
    final slot = widget.result.suggestedSlot;
    if (slot == null || _rechecking) return;
    setState(() => _rechecking = true);
    final app = context.read<AppState>();
    final navigator = Navigator.of(context);
    try {
      final next = await app.useSuggestedSlot(slot);
      if (!mounted) return;
      navigator.pushReplacement(MaterialPageRoute(
        builder: (_) => ResultScreen(result: next, backLabel: widget.backLabel),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _rechecking = false);
      showMessage(context, 'Could not check', e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final color = verdictColor(a.decision);
    final slot = a.workSlot;
    final day = siteDay(a.plannedStart);
    final dayLabel = widget.forManager ? formatDateLong(day) : formatRelativeDay(day, app.clock.today);
    final hours = a.periodEnd.difference(a.plannedStart);

    final String big;
    final String small;
    switch (a.decision) {
      case Decision.go:
        big = formatSlot(slot!.start, slot.end);
        small = 'Be down by ${formatClock(slot.end)}';
      case Decision.delay:
        big = formatSlot(slot!.start, slot.end);
        small = 'Not at ${formatClock(a.plannedStart)} · down by ${formatClock(slot.end)}';
      case Decision.noGo:
        big = 'No safe window';
        small = widget.forManager ? 'In working hours' : 'In the next ${hours.inHours} hours';
    }

    // The manager sees the whole day; the technician the next 24 hours.
    final timelineFrom = widget.forManager ? siteTimeToUtc(day, 0) : a.plannedStart;
    final timelineTo = widget.forManager ? siteTimeToUtc(day.add(const Duration(days: 1)), 0) : a.periodEnd;

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The banner.
          Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(AppSizes.cardRadius + 6)),
            ),
            padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 24),
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BackLink(widget.backLabel, color: Colors.white),
                  const SizedBox(height: 8),
                  Text(
                    '${a.task.label} · ${widget.forManager ? '${a.site.label} · ' : ''}$dayLabel',
                    style: AppText.subhead.copyWith(color: Colors.white),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      a.decision.label.toUpperCase(),
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 80,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.1,
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(big, style: AppText.largeTitle.copyWith(color: Colors.white, fontSize: 30)),
                  ),
                  const SizedBox(height: 2),
                  Text(small, style: AppText.body.copyWith(color: Colors.white)),
                ],
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSizes.page),
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                  ),
                  child: Text(explanations.explain(a), style: AppText.body),
                ),
                if (widget.result.hasYellowWarning) ...[
                  const SizedBox(height: 12),
                  _YellowWarningCard(
                    result: widget.result,
                    busy: _rechecking,
                    // Only the technician's own plan can move; a manager's
                    // job keeps the time it was given.
                    onUseSuggestion: widget.forManager || widget.result.assignedJobId != null
                        ? null
                        : _useSuggestion,
                  ),
                ],
                const SizedBox(height: 16),
                TimelineBar(
                  rows: widget.result.snapshot.rows,
                  task: a.task,
                  from: timelineFrom,
                  to: timelineTo,
                  slot: slot,
                  startLabel: widget.forManager ? '00:00' : 'Start',
                ),
                const SizedBox(height: 16),
                _LimitTable(a: a, rows: widget.result.snapshot.rows),
                if (sourceNote(widget.result.snapshot) case final note?) ...[
                  const SizedBox(height: 12),
                  Text(note, style: AppText.caption),
                ],
                if (widget.result.region?.problemText case final note?) ...[
                  const SizedBox(height: 12),
                  Text(note, style: AppText.caption),
                ],
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
              child: Column(
                children: [
                  if (widget.forManager) ...[
                    PillButton(
                      'Assign to a technician',
                      onPressed: slot == null ? null : () => showAssignSheet(context, a),
                    ),
                    for (final j in app.jobsFor(a.site.id, a.task.id, day))
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.text,
                          minimumSize: const Size.fromHeight(AppSizes.touch),
                          textStyle: AppText.headline,
                        ),
                        onPressed: () => unassignWithUndo(context, app, j),
                        icon: const Icon(Icons.undo_rounded),
                        label: Text('Unassign ${j.assignee}'),
                      ),
                  ]
                  else if (_canStart)
                    PillButton('Start task at ${formatClock(slot!.start)}', busy: _starting, onPressed: _start)
                  else
                    PillButton(
                      'Ask manager to check the week',
                      onPressed: () => showMessage(
                        context,
                        'Ask your site manager',
                        'Ask your site manager to check the week ahead. '
                            'In this demo nothing is sent.',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The yellow warning: a limit breaks within 4 h of the planned work, at
/// least 6 h after the check, at the site or around it (gusts, rain and
/// lightning upstream, ice within 25 km), plus the earliest safe slot in the
/// next 7 days.
class _YellowWarningCard extends StatelessWidget {
  final CheckResult result;
  final bool busy;

  /// Null hides the button.
  final VoidCallback? onUseSuggestion;

  const _YellowWarningCard({required this.result, required this.busy, required this.onUseSuggestion});

  @override
  Widget build(BuildContext context) {
    final step = result.warning;
    final nearby = result.regionWarnings;
    final slot = result.suggestedSlot;
    final String next;
    if (slot != null) {
      next = 'Earliest safe start in the next 7 days: ${formatDayTime(slot.start)}.';
    } else if (result.suggestionError != null) {
      next = 'Could not check the next 7 days: ${result.suggestionError}';
    } else {
      next = 'No safe window in the next 7 days of available data.';
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.18),
        border: Border.all(color: AppColors.warning, width: 1.5),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const StatusDot(AppColors.warning),
            const SizedBox(width: 10),
            Text('Yellow warning', style: AppText.headline.copyWith(color: AppColors.warningText)),
          ]),
          const SizedBox(height: 6),
          if (step != null)
            Text('At ${formatDayTime(step.time)}, ${describeStep(step)}.', style: AppText.body),
          for (final w in nearby) ...[
            if (step != null || w != nearby.first) const SizedBox(height: 4),
            Text(describeRegionWarning(w), style: AppText.body),
          ],
          const SizedBox(height: 4),
          Text(
            nearby.isEmpty
                ? 'That is within ${yellowWarningMargin.inHours} h of the planned work, '
                    'and the forecast may still change.'
                : 'That is within ${yellowWarningMargin.inHours} h of the planned work. '
                    'The forecast may still change, and weather nearby can reach the site.',
            style: AppText.body,
          ),
          const SizedBox(height: 8),
          Text(next, style: AppText.subhead),
          if (slot != null && onUseSuggestion != null) ...[
            const SizedBox(height: 12),
            PillButton(
              'Use suggested time',
              style: PillStyle.tinted,
              color: AppColors.warningText,
              busy: busy,
              onPressed: onUseSuggestion,
            ),
          ],
        ],
      ),
    );
  }
}

/// Every weather limit of the task over the checked hours: the worst
/// forecast value next to the limit, and when it breaks. Broken limits come
/// first, so the reason it is not a Go is at the top.
class _LimitTable extends StatelessWidget {
  final Assessment a;
  final List<WeatherRow> rows;

  const _LimitTable({required this.a, required this.rows});

  @override
  Widget build(BuildContext context) {
    final all = limitSummaries(a, rows);
    final broken = all.where((s) => s.breaks).length;
    return Container(
      key: const ValueKey('limit-table'),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.cardBorder),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text(
              broken == 0
                  ? 'All ${all.length} limits hold'
                  : '$broken of ${all.length} limits break',
              style: AppText.title3,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'Worst forecast value, ${formatSlot(a.plannedStart, a.periodEnd)}',
              style: AppText.subhead,
            ),
          ),
          for (var i = 0; i < all.length; i++) ...[
            if (i > 0) const Divider(height: 0.5, thickness: 0.5, indent: 16, color: AppColors.separator),
            _LimitRow(all[i]),
          ],
        ],
      ),
    );
  }
}

class _LimitRow extends StatelessWidget {
  final LimitSummary s;
  const _LimitRow(this.s);

  @override
  Widget build(BuildContext context) {
    final r = s.rule;
    final (IconData icon, Color color, Color fill) = s.breaks
        ? (Icons.cancel_rounded, AppColors.noGoIcon, AppColors.noGoFill)
        : s.tight
            ? (Icons.warning_rounded, AppColors.delayIcon, AppColors.delayFill)
            : (Icons.check_circle_rounded, AppColors.goIcon, AppColors.goTint);
    final value = s.worst == null ? '–' : '${formatNumber(s.worst!)}${r.unitSuffix}';
    final String detail;
    if (s.worst == null) {
      detail = 'No forecast value';
    } else if (s.breaks) {
      final from = formatClock(s.firstBreak!);
      final to = formatClock(s.lastBreak!.add(forecastStep));
      detail = '${s.breakWord[0].toUpperCase()}${s.breakWord.substring(1)} $from–$to'
          '${s.broken < s.lastBreak!.add(forecastStep).difference(s.firstBreak!) ? ' (on and off, ${formatDuration(s.broken)})' : ''}';
    } else if (s.tight) {
      detail = 'Close to the limit at ${formatClock(s.worstTime!)}';
    } else {
      detail = 'Holds all day';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.label, style: AppText.headline),
                Text(detail, style: AppText.subhead.copyWith(color: s.breaks ? AppColors.text : null)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  value,
                  style: AppText.headline.copyWith(fontWeight: FontWeight.w800, fontFeatures: tabularFigures),
                ),
              ),
              const SizedBox(height: 2),
              Text('limit ${r.limitText.replaceFirst('<=', '≤').replaceFirst('>=', '≥')}', style: AppText.subhead.copyWith(fontFeatures: tabularFigures)),
            ],
          ),
        ],
      ),
    );
  }
}
