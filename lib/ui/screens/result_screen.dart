import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/interfaces.dart';
import '../../core/engine.dart';
import '../../core/explain.dart' show bufferWarning;
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/timeline_bar.dart';
import '../widgets/verdict.dart';
import 'assign_crew_sheet.dart';
import 'plan_screen.dart' show forecastLine;

/// Writes the "Why" text. Rule-based for now; an AI version can replace it.
const ExplanationProvider explanations = RuleExplanation();

/// Go, Delay or No-Go in the "Banner" layout: a big coloured header with
/// the verdict and window, the reason, and a timeline.
///
/// The technician sees "Start task"; the manager (day detail) sees
/// "Assign to a crew".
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

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final color = verdictColor(a.decision);
    final slot = a.workSlot;
    final buffer = widget.forManager ? a.buffer : null;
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
                if (buffer != null) ...[
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    decoration: BoxDecoration(
                      color: AppColors.delay.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Nearby weather warning', style: AppText.headline),
                        const SizedBox(height: 6),
                        Text(bufferWarning(buffer), style: AppText.body),
                        if (buffer.status == BufferStatus.breached) ...[
                          const SizedBox(height: 6),
                          Text(
                            slot == null
                                ? 'No other time in working hours stays clear, so this day is No-Go.'
                                : 'Moved to ${formatSlot(slot.start, slot.end)}.',
                            style: AppText.body.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Why', style: AppText.footnote),
                      const SizedBox(height: 6),
                      Text(explanations.explain(a), style: AppText.body),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TimelineBar(
                  rows: widget.result.snapshot.rows,
                  task: a.task,
                  from: timelineFrom,
                  to: timelineTo,
                  slot: slot,
                  startLabel: widget.forManager ? '00:00' : 'Start',
                ),
                const SizedBox(height: 12),
                Text(
                  'Green: all limits hold. Amber: close to a limit. Red: a limit breaks. '
                  'Times are local. ${forecastLine(widget.result.snapshot)}',
                  style: AppText.caption,
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
              child: Column(
                children: [
                  if (widget.forManager)
                    PillButton(
                      'Assign to a crew',
                      onPressed: slot == null ? null : () => showAssignCrewSheet(context, a),
                    )
                  else if (_canStart) ...[
                    PillButton('Start task at ${formatClock(slot!.start)}', busy: _starting, onPressed: _start),
                    const SizedBox(height: 8),
                    const Text('Hands busy? Hold a volume button to start.', style: AppText.footnote),
                  ] else
                    PillButton(
                      'Ask manager to check the week',
                      onPressed: () => showMessage(
                        context,
                        'Ask your site manager',
                        'Ask your site manager to check the week ahead. '
                            'In this demo nothing is sent.',
                      ),
                    ),
                  const SizedBox(height: 6),
                  const Text('WeDriGo checks the weather only.', style: AppText.footnote),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
