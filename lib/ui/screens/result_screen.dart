import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/assistant.dart' show AiLanguage, AiText, translateText;
import '../../ai/interfaces.dart';
import '../../core/calendar_export.dart';
import '../../core/engine.dart';
import '../../core/explain.dart' show describeRegionWarning, describeStep;
import '../../core/format.dart';
import '../../core/reason_rows.dart';
import '../../core/weather.dart' show WeatherRow;
import '../../data/repositories.dart' show AssignedJob;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/timeline_bar.dart';
import '../platform/save_file.dart';
import '../widgets/verdict.dart';
import 'assign_sheet.dart';
import 'plan_parts.dart' show WorkStatus, sourceNote;
import 'plan_screen.dart' show needsText;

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

  /// Manager's day: a limit that breaks within 4 h after the work slot.
  final StepCheck? turn;

  const ResultScreen({
    super.key,
    required this.result,
    this.forManager = false,
    this.backLabel = 'Plan',
    this.turn,
  });

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  final _volume = VolumeButtonHold();
  bool _starting = false;
  bool _rechecking = false;
  bool _savingLater = false;

  /// The "Why" text in the chosen language, and the language it was made for.
  Future<AiText>? _why;
  AiLanguage? _whyLanguage;

  /// The day as checked; its verdict stays on the banner.
  Assessment get checked => widget.result.assessment;

  /// The manager dragged the work slot: the day checked again from that
  /// start. Null while the slot is where the check put it.
  Assessment? _moved;

  /// False while the dragged slot sits where a limit breaks.
  bool _movedOk = true;

  /// What the slot, reasons, limit table and Assign use.
  Assessment get a => _moved ?? checked;

  /// The manager can move a slot that is shorter than the working hours.
  bool get _canMoveSlot =>
      widget.forManager &&
      checked.workSlot != null &&
      _latestStart.isAfter(checked.plannedStart);

  DateTime get _latestStart => checked.periodEnd.subtract(checked.required);

  /// The day checked from [start]: Go when every limit holds from there.
  Assessment _checkFrom(DateTime start) => checkTask(
    rows: widget.result.snapshot.rows,
    task: checked.task,
    site: checked.site,
    plannedStart: start,
    required: checked.required,
    periodEnd: checked.periodEnd,
  );

  void _dragSlot(DateTime start) {
    final at = _checkFrom(start);
    setState(() {
      _moved = start == checked.workSlot!.start ? null : at;
      _movedOk = at.decision == Decision.go;
      // Keep the box under the finger even where a limit breaks.
      if (!_movedOk) _moved = _withSlot(at, start);
    });
  }

  /// [at] with its slot put at [start], for drawing the box while dragging.
  Assessment _withSlot(Assessment at, DateTime start) => Assessment(
    decision: at.decision,
    task: at.task,
    site: at.site,
    plannedStart: at.plannedStart,
    required: at.required,
    periodEnd: at.periodEnd,
    workSlot: TimeSlot(start, start.add(at.required)),
    suitableWindow: at.suitableWindow,
    plannedBreach: at.plannedBreach,
    windowEndBreach: at.windowEndBreach,
    margins: at.margins,
    checks: at.checks,
    descent: at.descent,
  );

  /// Let go where a limit breaks: snap to the nearest start where all hold.
  void _endDrag() {
    if (_movedOk) return;
    final wanted = _moved?.workSlot?.start ?? checked.workSlot!.start;
    DateTime? best;
    for (
      var t = checked.plannedStart;
      !t.isAfter(_latestStart);
      t = t.add(forecastStep)
    ) {
      if (_checkFrom(t).decision != Decision.go) continue;
      if (best == null ||
          t.difference(wanted).abs() < best.difference(wanted).abs())
        best = t;
    }
    _dragSlot(best ?? checked.workSlot!.start);
  }

  /// Weather that turns after the slot: recomputed for a moved slot.
  StepCheck? get _turn {
    final moved = _moved;
    if (moved == null) return widget.turn;
    if (!widget.forManager || moved.workSlot == null) return null;
    return weatherTurnAfter(
      rows: widget.result.snapshot.rows,
      task: moved.task,
      slot: moved.workSlot!,
    );
  }

  bool get _canStart {
    if (widget.forManager || a.decision == Decision.noGo) return false;
    final jobId = widget.result.assignedJobId;
    if (widget.result.requiresPairedAssignment && jobId == null) return false;
    return jobId == null || context.read<AppState>().hasTwoTechnicians(jobId);
  }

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
    final app = context.read<AppState>();
    final jobId = widget.result.assignedJobId;
    if ((widget.result.requiresPairedAssignment && jobId == null) ||
        (jobId != null && !app.hasTwoTechnicians(jobId))) {
      await showMessage(
        context,
        'Second technician needed',
        'A second technician must be assigned before this task can start.',
      );
      return;
    }
    setState(() => _starting = true);
    await app.startTask(widget.result);
    if (!mounted) return;
    // The root now shows the active task screen.
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  }

  /// The work slot as a calendar file (.ics): Go the planned slot, Delay
  /// the later safe slot, with the verdict and reasons as at export time.
  Future<bool> _exportCalendar(AppState app) async {
    final slot = a.workSlot!;
    final task = a.task;
    final site = a.site;
    final details = <String>[
      'Work slot: ${formatDayTime(slot.start)}–${formatClock(slot.end)} (local time at the site)',
      'Site: ${site.label} (${site.lat.toStringAsFixed(4)}, ${site.lon.toStringAsFixed(4)})',
      'WeDriGo at export: ${WorkStatus.of(a).text}. ${actionLine(a)}',
      ...reasonRows(a).map((r) => '- $r'),
      needsText(task),
    ];
    final ics = buildIcs(
      uid: '${task.id}-${icsTime(slot.start)}-${site.id}@wedrigo',
      start: slot.start,
      end: slot.end,
      now: app.clock.now,
      summary: task.label,
      location: site.label,
      geo: (lat: site.lat, lon: site.lon),
      description: details.join('\n'),
    );
    final day = icsTime(slot.start).substring(0, 8);
    return saveTextFile('wedrigo-${task.id}-$day.ics', ics, 'text/calendar');
  }

  /// "Start later": asks whether to add it to the calendar too, saves the
  /// slot to My jobs (and the calendar on yes), then goes back.
  Future<void> _startLater(AppState app) async {
    if (_savingLater) return;
    final slot = a.workSlot!;
    final calendar = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('start-later-dialog'),
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        ),
        title: const Text(
          'Save to your calendar too?',
          style: AppText.headline,
        ),
        content: Text(
          '${a.task.label}, ${formatDayTime(slot.start)}–${formatClock(slot.end)} '
          'goes to My jobs. You can also add it to your calendar.',
          style: AppText.body,
        ),
        actions: [
          TextButton(
            key: const ValueKey('jobs-only'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'Only My jobs',
              style: AppText.headline.copyWith(color: AppColors.secondary),
            ),
          ),
          TextButton(
            key: const ValueKey('add-to-calendar'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              'Add to calendar',
              style: AppText.headline.copyWith(color: AppColors.accent),
            ),
          ),
        ],
      ),
    );
    // Tapping outside the dialog cancels.
    if (calendar == null || !mounted) return;
    setState(() => _savingLater = true);
    await app.saveForLater(a);
    final exported = calendar ? await _exportCalendar(app) : false;
    if (!mounted) return;
    final when = formatDayTime(slot.start);
    showToast(
      context,
      !calendar
          ? 'Saved to My jobs: ${a.task.label}, $when.'
          : exported
          ? 'Saved to My jobs and your calendar: ${a.task.label}, $when.'
          : 'Saved to My jobs. Calendar export is not available on this device yet.',
    );
    Navigator.of(context).maybePop();
  }

  /// Asks before starting: the task starts now, with the work slot and the
  /// time to be down. The hands-busy volume hold starts without asking.
  Future<void> _confirmStart() async {
    final slot = a.workSlot!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('confirm-start'),
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        ),
        title: const Text('Start the task now?', style: AppText.headline),
        content: Text(
          '${a.task.label} at ${a.site.label}.\n'
          'Work ${formatSlot(slot.start, slot.end)}, be down by ${formatClock(slot.end)}.',
          style: AppText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'Cancel',
              style: AppText.headline.copyWith(color: AppColors.secondary),
            ),
          ),
          TextButton(
            key: const ValueKey('confirm-start-button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              'Start now',
              style: AppText.headline.copyWith(color: AppColors.accent),
            ),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _start();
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
      navigator.pushReplacement(
        MaterialPageRoute(
          builder: (_) =>
              ResultScreen(result: next, backLabel: widget.backLabel),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _rechecking = false);
      showMessage(context, 'Could not check', e.toString());
    }
  }

  /// The rule-based reason, translated when another language is chosen.
  Widget _whyText(AiLanguage language) {
    final english = explanations.explain(_movedOk ? a : checked);
    if (language == AiLanguage.english)
      return Text(english, style: AppText.body);
    if (_whyLanguage != language) {
      _whyLanguage = language;
      _why = translateText(english, language);
    }
    return FutureBuilder<AiText>(
      future: _why,
      builder: (_, snap) =>
          Text(snap.data?.text ?? english, style: AppText.body),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final color = verdictColor(checked.decision);
    // Black on every banner fill: at least 8:1, readable in glare.
    const onBanner = AppColors.text;
    final slot = a.workSlot;
    final day = siteDay(a.plannedStart);
    final dayLabel = widget.forManager
        ? formatDateLong(day)
        : formatRelativeDay(day, app.clock.today);
    final hours = a.periodEnd.difference(a.plannedStart);
    final assignedJobId = widget.result.assignedJobId;
    final pairingNeeded =
        !widget.forManager &&
        (assignedJobId == null
            ? widget.result.requiresPairedAssignment
            : !app.hasTwoTechnicians(assignedJobId));
    final dayJobs = widget.forManager
        ? app.jobsFor(a.site.id, a.task.id, day)
        : const <AssignedJob>[];
    final needsPartner = dayJobs
        .where((j) => !app.hasTwoTechnicians(j.id))
        .firstOrNull;
    final unassignableJobs = <AssignedJob>[];
    final seenTeams = <String>{};
    for (final job in dayJobs) {
      if ((app.canUnassign(job.id) || app.canUnassignTeam(job.id)) &&
          seenTeams.add(job.teamKey)) {
        unassignableJobs.add(job);
      }
    }

    final String big;
    final String small;
    // The manager plans the day, so no "be down by" or "not at 09:00": the
    // planned time is just the start of working hours.
    final manager = widget.forManager;
    switch (checked.decision) {
      case Decision.go:
        big = formatSlot(slot!.start, slot.end);
        small = manager
            ? 'Work must end by ${formatClock(slot.end)}'
            : 'Be down by ${formatClock(slot.end)}';
      case Decision.delay:
        big = formatSlot(slot!.start, slot.end);
        small = manager
            ? 'Weather allows a later start · work must end by ${formatClock(slot.end)}'
            : 'Not at ${formatClock(a.plannedStart)} · down by ${formatClock(slot.end)}';
      case Decision.noGo:
        big = 'No safe window';
        small = widget.forManager
            ? 'In working hours'
            : 'In the next ${hours.inHours} hours';
    }
    final String shownSmall = _moved != null && slot != null
        ? (_movedOk
              ? 'Moved by you · all limits hold · ends ${formatClock(slot.end)}'
              : 'A limit breaks in this slot')
        : small;

    // The manager sees the whole day; the technician the next 24 hours.
    final timelineFrom = widget.forManager
        ? siteTimeToUtc(day, 0)
        : a.plannedStart;
    final timelineTo = widget.forManager
        ? siteTimeToUtc(day.add(const Duration(days: 1)), 0)
        : a.periodEnd;

    return Scaffold(
      // The banner scrolls with the page, so the reasons and the limit table
      // get the whole screen once read.
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          // The banner.
          Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(AppSizes.cardRadius + 6),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(
              AppSizes.page,
              0,
              AppSizes.page,
              24,
            ),
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BackLink(widget.backLabel, color: onBanner),
                  const SizedBox(height: 8),
                  Text(
                    '${a.task.label} · ${widget.forManager ? '${a.site.label} · ' : ''}$dayLabel',
                    style: AppText.subhead.copyWith(color: onBanner),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      checked.decision.label.toUpperCase(),
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 80,
                        fontWeight: FontWeight.w800,
                        color: onBanner,
                        height: 1.1,
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      big,
                      style: AppText.largeTitle.copyWith(
                        color: onBanner,
                        fontSize: 30,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shownSmall,
                    style: AppText.body.copyWith(color: onBanner),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSizes.page),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                  ),
                  child: _whyText(app.language),
                ),
                if (_turn case final turn? when slot != null && _movedOk) ...[
                  const SizedBox(height: 12),
                  _WeatherTurnCard(turn: turn, slotEnd: slot.end),
                ],
                if (widget.result.hasYellowWarning) ...[
                  const SizedBox(height: 12),
                  _YellowWarningCard(
                    result: widget.result,
                    busy: _rechecking,
                    // Only the technician's own plan can move; a manager's
                    // job keeps the time it was given.
                    onUseSuggestion:
                        widget.forManager || widget.result.assignedJobId != null
                        ? null
                        : _useSuggestion,
                  ),
                ],
                if (pairingNeeded)
                  Container(
                    key: const ValueKey('second-technician-warning'),
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.18),
                      border: Border.all(color: AppColors.warning, width: 1.5),
                      borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Second technician needed',
                          style: AppText.headline.copyWith(
                            color: AppColors.warningText,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          assignedJobId == null
                              ? 'A second technician must be assigned before you can start this task.'
                              : 'A second technician must join this job before you can start.',
                          style: AppText.body,
                        ),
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
                  onSlotDrag: _canMoveSlot ? _dragSlot : null,
                  onSlotDragEnd: _canMoveSlot ? _endDrag : null,
                  slotMin: checked.plannedStart,
                  slotMax: _latestStart,
                  slotOk: _movedOk,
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
        ],
      ),
      // In the bottom bar slot, so a snackbar (Undo) floats above the buttons
      // instead of covering them.
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSizes.page,
            8,
            AppSizes.page,
            8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.forManager && slot == null) ...[
                if (needsPartner != null) ...[
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Add a second technician to this job before it can start.',
                      textAlign: TextAlign.center,
                      style: AppText.subhead,
                    ),
                  ),
                  PillButton(
                    'Add another technician',
                    key: const ValueKey('add-second-technician'),
                    style: PillStyle.tinted,
                    onPressed: () => showAssignSheet(
                      context,
                      null,
                      existingJob: needsPartner,
                    ),
                  ),
                ] else ...[
                  // No dead grey button: say why, and offer the way on.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Nothing to assign: no safe ${formatDuration(a.required)} window on this day.',
                      textAlign: TextAlign.center,
                      style: AppText.subhead,
                    ),
                  ),
                  PillButton(
                    'Pick another day',
                    key: const ValueKey('pick-another-day'),
                    style: PillStyle.tinted,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ] else if (widget.forManager) ...[
                ToastAnchor(
                  child: Builder(
                    builder: (anchor) => PillButton(
                      needsPartner != null
                          ? 'Add another technician'
                          : _moved == null
                          ? 'Assign to a technician'
                          : 'Assign ${formatSlot(slot!.start, slot.end)}',
                      key: const ValueKey('assign-day'),
                      onPressed: !_movedOk
                          ? null
                          : () {
                              if (needsPartner != null) {
                                showAssignSheet(
                                  context,
                                  null,
                                  existingJob: needsPartner,
                                  anchor: anchor,
                                );
                              } else {
                                showAssignSheet(
                                  context,
                                  a,
                                  turn: _turn,
                                  anchor: anchor,
                                );
                              }
                            },
                    ),
                  ),
                ),
                for (final j in unassignableJobs)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.text,
                      minimumSize: const Size.fromHeight(AppSizes.touch),
                      textStyle: AppText.headline,
                    ),
                    onPressed: () => unassignWithUndo(context, app, j),
                    icon: const Icon(Icons.undo_rounded),
                    label: Text(
                      app.canUnassignTeam(j.id)
                          ? 'Unassign both technicians'
                          : 'Unassign ${j.assignee}',
                    ),
                  ),
              ] else if (_canStart || (pairingNeeded && slot != null)) ...[
                PillButton(
                  'Start task at ${formatClock(slot!.start)}',
                  busy: _starting,
                  color: _canStart ? AppColors.accent : AppColors.grey,
                  onPressed: _canStart
                      ? _confirmStart
                      : () => showMessage(
                          context,
                          'Second technician needed',
                          'Another technician needs to be assigned before you can start.',
                        ),
                ),
              ] else if (pairingNeeded) ...[
                const SizedBox(height: AppSizes.touch),
              ] else
                PillButton(
                  'Ask ${app.managerName} to check the week',
                  key: const ValueKey('ask-manager'),
                  onPressed: () async {
                    final sent = await app.askManagerToCheckWeek(a);
                    if (!context.mounted) return;
                    showToast(
                      context,
                      sent
                          ? 'Sent to ${app.managerName} in WeDriGo. Their job for you will appear in My jobs.'
                          : 'Already sent. ${app.managerName} has not answered yet.',
                    );
                  },
                ),
              // Saving an unassigned task to My jobs is safe even when the
              // pair is incomplete; starting it remains blocked above.
              if (!widget.forManager &&
                  widget.result.assignedJobId == null &&
                  slot != null)
                TextButton.icon(
                  key: const ValueKey('start-later'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.text,
                    minimumSize: const Size.fromHeight(AppSizes.touch),
                    textStyle: AppText.headline,
                  ),
                  onPressed: _savingLater ? null : () => _startLater(app),
                  icon: const Icon(Icons.schedule_rounded),
                  label: const Text('Start later'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Manager's day: the weather turns soon after the work slot ends. Yellow,
/// like the technician's warning; information only.
class _WeatherTurnCard extends StatelessWidget {
  final StepCheck turn;
  final DateTime slotEnd;

  const _WeatherTurnCard({required this.turn, required this.slotEnd});

  @override
  Widget build(BuildContext context) {
    final gap = turn.time.difference(slotEnd);
    final after = gap <= Duration.zero
        ? 'right after the work ends'
        : '${formatDuration(gap)} after the work ends';
    return Container(
      key: const ValueKey('weather-turn'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.18),
        border: Border.all(color: AppColors.warning, width: 1.5),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const StatusDot(AppColors.warning),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Weather turns at ${formatClock(turn.time)}',
                  style: AppText.headline.copyWith(
                    color: AppColors.warningText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${describeStep(turn)[0].toUpperCase()}${describeStep(turn).substring(1)}, $after. '
            'There is no time to spare: the work must end on time. Check again the day before.',
            style: AppText.body,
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

  const _YellowWarningCard({
    required this.result,
    required this.busy,
    required this.onUseSuggestion,
  });

  @override
  Widget build(BuildContext context) {
    final step = result.warning;
    final nearby = result.regionWarnings;
    final slot = result.suggestedSlot;
    final String next;
    if (slot != null) {
      next = 'Next suitable start: ${formatDayTime(slot.start)}.';
    } else if (result.suggestionError != null) {
      next = "We couldn't check for another time just now. Please try again later.";
    } else {
      next = 'No suitable start time was found in the coming days.';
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
          Row(
            children: [
              const StatusDot(AppColors.warning),
              const SizedBox(width: 10),
              Text(
                'Weather warning',
                style: AppText.headline.copyWith(color: AppColors.warningText),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (step != null)
            Text(
              'At ${formatDayTime(step.time)}, ${describeStep(step)}.',
              style: AppText.body,
            ),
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
    // With a work slot, the table covers the slot: that is what the verdict
    // is about. Limits that break later in the period are noted per row.
    final slot = a.workSlot;
    final from = slot?.start ?? a.plannedStart;
    final to = slot?.end ?? a.periodEnd;
    final all = limitSummaries(a, rows, from: from, to: to);
    final whole = slot == null
        ? null
        : {for (final s in limitSummaries(a, rows)) s.rule: s};
    final broken = all.where((s) => s.breaks).length;
    final range = formatSlot(from, to);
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
                  ? 'All ${all.length} limits hold${slot == null ? '' : ' during the work'}'
                  : '$broken of ${all.length} limits break${slot == null ? '' : ' during the work'}',
              style: AppText.title3,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Worst forecast value, $range', style: AppText.subhead),
          ),
          for (var i = 0; i < all.length; i++) ...[
            if (i > 0)
              const Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 16,
                color: AppColors.separator,
              ),
            _LimitRow(
              all[i],
              range: range,
              later: whole?[all[i].rule],
              slotEnd: slot?.end,
            ),
          ],
        ],
      ),
    );
  }
}

class _LimitRow extends StatelessWidget {
  final LimitSummary s;

  /// "09:00–13:00": what the row covers.
  final String range;

  /// The same limit over the whole checked period, to mention a break after
  /// the work slot (ending at [slotEnd]).
  final LimitSummary? later;
  final DateTime? slotEnd;

  const _LimitRow(this.s, {required this.range, this.later, this.slotEnd});

  @override
  Widget build(BuildContext context) {
    final r = s.rule;
    final (IconData icon, Color color, Color fill) = s.breaks
        ? (Icons.cancel_rounded, AppColors.noGoIcon, AppColors.noGoFill)
        : s.tight
        ? (Icons.warning_rounded, AppColors.delayIcon, AppColors.delayFill)
        : (Icons.check_circle_rounded, AppColors.goIcon, AppColors.goTint);
    final value = s.worst == null
        ? '–'
        : '${formatNumber(s.worst!)}${r.unitShown}';
    final String detail;
    if (s.worst == null) {
      detail = 'No forecast value';
    } else if (s.breaks) {
      final from = formatClock(s.firstBreak!);
      final to = formatClock(s.lastBreak!.add(forecastStep));
      detail =
          '${s.breakWord[0].toUpperCase()}${s.breakWord.substring(1)} $from–$to'
          '${s.broken < s.lastBreak!.add(forecastStep).difference(s.firstBreak!) ? ' (on and off, ${formatDuration(s.broken)})' : ''}';
    } else {
      final base = s.tight
          ? 'Close to the limit at ${formatClock(s.worstTime!)}'
          : 'Holds $range';
      final l = later;
      final end = slotEnd;
      // Breaks after the work: say when, so "holds" is not read as all day.
      final first = l?.firstBreak;
      final after = end != null && first != null && !first.isBefore(end)
          ? first
          : null;
      detail = after == null
          ? base
          : '$base · ${s.breakWord} from ${formatClock(after)}';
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
                Text(
                  detail,
                  style: AppText.subhead.copyWith(
                    color: s.breaks ? AppColors.text : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  value,
                  style: AppText.headline.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'limit ${r.limitShown}',
                style: AppText.subhead.copyWith(fontFeatures: tabularFigures),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
