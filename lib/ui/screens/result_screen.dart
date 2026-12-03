import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/interfaces.dart';
import '../../core/calendar_export.dart';
import '../../core/engine.dart';
import '../../core/explain.dart' show afterWorkText, plainRegionWarning;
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
import '../../l10n/tr.dart';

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
    if (moved == null) {
      if (widget.forManager) return widget.turn;
      // Technician: weather that turns soon after their work slot.
      final slot = a.workSlot;
      return slot == null
          ? null
          : weatherTurnAfter(
              rows: widget.result.snapshot.rows,
              task: a.task,
              slot: slot,
            );
    }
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
        tr('Second technician needed'),
        tr('A second technician must be assigned before this task can start.'),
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
      trf('Work slot: {0}–{1} (local time at the site)', [formatDayTime(slot.start), formatClock(slot.end)]),
      trf('Site: {0} ({1}, {2})', [site.label, site.lat.toStringAsFixed(4), site.lon.toStringAsFixed(4)]),
      trf('WeDriGo at export: {0}. {1}', [WorkStatus.of(a).text, actionLine(a)]),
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
        title: Text(
          tr('Save to your calendar too?'),
          style: AppText.headline,
        ),
        content: Text(
          trf('{0}, {1}–{2} goes to My jobs. You can also add it to your calendar.', [a.task.label, formatDayTime(slot.start), formatClock(slot.end)]),
          style: AppText.body,
        ),
        actions: [
          TextButton(
            key: const ValueKey('jobs-only'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              tr('Only My jobs'),
              style: AppText.headline.copyWith(color: AppColors.secondary),
            ),
          ),
          TextButton(
            key: const ValueKey('add-to-calendar'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              tr('Add to calendar'),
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
          ? trf('Saved to My jobs: {0}, {1}.', [a.task.label, when])
          : exported
          ? trf('Saved to My jobs and your calendar: {0}, {1}.', [a.task.label, when])
          : tr('Saved to My jobs. Calendar export is not available on this device yet.'),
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
        title: Text(tr('Start the task now?'), style: AppText.headline),
        content: Text(
          trf('{0} at {1}.\nWork {2}, be down by {3}.', [a.task.label, a.site.label, formatSlot(slot.start, slot.end), formatClock(slot.end)]),
          style: AppText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              tr('Cancel'),
              style: AppText.headline.copyWith(color: AppColors.secondary),
            ),
          ),
          TextButton(
            key: const ValueKey('confirm-start-button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              tr('Start now'),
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
      showMessage(context, tr('Could not check'), e.toString());
    }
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

    final String big;
    final String small;
    // The manager plans the day, so no "be down by" or "not at 09:00": the
    // planned time is just the start of working hours.
    final manager = widget.forManager;
    switch (checked.decision) {
      case Decision.go:
        big = formatSlot(slot!.start, slot.end);
        small = manager
            ? trf('Work must end by {0}', [formatClock(slot.end)])
            : trf('Be down by {0}', [formatClock(slot.end)]);
      case Decision.delay:
        big = formatSlot(slot!.start, slot.end);
        small = manager
            ? trf('Weather allows a later start · work must end by {0}', [formatClock(slot.end)])
            : trf('Not at {0} · down by {1}', [formatClock(a.plannedStart), formatClock(slot.end)]);
      case Decision.noGo:
        big = tr('No safe window');
        small = widget.forManager
            ? tr('In working hours')
            : trf('In the next {0} hours', [hours.inHours]);
    }
    final String shownSmall = _moved != null && slot != null
        ? (_movedOk
              ? trf('Moved by you · all limits hold · ends {0}', [formatClock(slot.end)])
              : tr('A limit breaks in this slot'))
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
                      tr(checked.decision.label.toUpperCase()),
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
                // One yellow box: the warning near the planned work, weather
                // around the site, and weather that turns soon after the work.
                if (widget.result.hasYellowWarning ||
                    (_turn != null && slot != null && _movedOk))
                  _YellowWarningCard(
                    result: widget.result,
                    afterWork: _turn != null && slot != null && _movedOk
                        ? afterWorkText(_turn!, slot.end)
                        : null,
                    busy: _rechecking,
                    // Only the technician's own plan can move; a manager's
                    // job keeps the time it was given.
                    onUseSuggestion:
                        widget.forManager || widget.result.assignedJobId != null
                        ? null
                        : _useSuggestion,
                  ),
                if (pairingNeeded)
                  Container(
                    key: const ValueKey('second-technician-warning'),
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    decoration: BoxDecoration(
                      color: AppColors.staffingTint,
                      border: Border.all(color: AppColors.staffing, width: 1.5),
                      borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.group_add_rounded,
                              size: 22,
                              color: AppColors.staffingText,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('Second technician needed'),
                                style: AppText.headline.copyWith(
                                  color: AppColors.staffingText,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          assignedJobId == null
                              ? tr('A second technician must be assigned before you can start this task.')
                              : tr('A second technician must join this job before you can start.'),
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
                  startLabel: widget.forManager ? '00:00' : tr('Start'),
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
                // At the very end of the page: only seen after scrolling down.
                if (!widget.forManager && slot != null) ...[
                  const SizedBox(height: 16),
                  TextButton.icon(
                    key: const ValueKey('add-to-calendar-bottom'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.text,
                      minimumSize: const Size.fromHeight(AppSizes.touch),
                      textStyle: AppText.headline,
                    ),
                    onPressed: () async {
                      final ok = await _exportCalendar(app);
                      if (!context.mounted) return;
                      showToast(
                        context,
                        ok
                            ? trf('Calendar file saved: {0}, {1}.', [a.task.label, formatDayTime(slot.start)])
                            : tr('Could not save the calendar file.'),
                      );
                    },
                    icon: const Icon(Icons.event_rounded),
                    label: Text(tr('Add to calendar')),
                  ),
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
                  Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      tr('Add a second technician to this job before it can start.'),
                      textAlign: TextAlign.center,
                      style: AppText.subhead,
                    ),
                  ),
                  PillButton(
                    tr('Add another technician'),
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
                      trf('Nothing to assign: no safe {0} window on this day.', [formatDuration(a.required)]),
                      textAlign: TextAlign.center,
                      style: AppText.subhead,
                    ),
                  ),
                  PillButton(
                    tr('Pick another day'),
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
                          ? tr('Add another technician')
                          : _moved == null
                          ? tr('Assign to a technician')
                          : trf('Assign {0}', [formatSlot(slot!.start, slot.end)]),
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
                // One button for everyone on this task today; with more
                // than one person or pair it opens a sheet to choose.
                if (dayJobs.isNotEmpty)
                  TextButton.icon(
                    key: const ValueKey('unassign-day'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.text,
                      minimumSize: const Size.fromHeight(AppSizes.touch),
                      textStyle: AppText.headline,
                    ),
                    onPressed: () => unassignWithUndo(context, app, dayJobs),
                    icon: const Icon(Icons.undo_rounded),
                    label: Text(unassignLabel(app, dayJobs)),
                  ),
              ] else if (_canStart || (pairingNeeded && slot != null)) ...[
                PillButton(
                  trf('Start task at {0}', [formatClock(slot!.start)]),
                  busy: _starting,
                  color: _canStart ? AppColors.accent : AppColors.grey,
                  onPressed: _canStart
                      ? _confirmStart
                      : () => showMessage(
                          context,
                          tr('Second technician needed'),
                          tr('Another technician needs to be assigned before you can start.'),
                        ),
                ),
              ] else if (pairingNeeded) ...[
                const SizedBox(height: AppSizes.touch),
              ] else
                PillButton(
                  trf('Ask {0} to check the week', [app.managerName]),
                  key: const ValueKey('ask-manager'),
                  onPressed: () async {
                    final sent = await app.askManagerToCheckWeek(a);
                    if (!context.mounted) return;
                    showToast(
                      context,
                      sent
                          ? trf('Sent to {0} in WeDriGo. Their job for you will appear in My jobs.', [app.managerName])
                          : trf('Already sent. {0} has not answered yet.', [app.managerName]),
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
                  label: Text(tr('Start later')),
                ),
            ],
          ),
        ),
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

  /// Weather that turns soon after the work, in plain words ([afterWorkText]).
  final String? afterWork;

  /// Null hides the button.
  final VoidCallback? onUseSuggestion;

  const _YellowWarningCard({
    required this.result,
    required this.busy,
    this.afterWork,
    required this.onUseSuggestion,
  });

  @override
  Widget build(BuildContext context) {
    final step = result.warning;
    final nearby = result.regionWarnings;
    final slot = step == null && nearby.isEmpty ? null : result.suggestedSlot;
    final String? next;
    if (step == null && nearby.isEmpty) {
      next = null;
    } else if (slot != null) {
      next = trf('Next suitable start: {0}.', [formatDayTime(slot.start)]);
    } else if (result.suggestionError != null) {
      next = tr('We couldn\'t check for another time just now. Please try again later.');
    } else {
      next = tr('No suitable start time was found in the coming days.');
    }
    return Container(
      key: const ValueKey('yellow-warning'),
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
                tr('Weather warning'),
                style: AppText.headline.copyWith(color: AppColors.warningText),
              ),
            ],
          ),
          if (step != null) ...[
            const SizedBox(height: 6),
            Text(
              trf('The weather may become unsafe around your planned work, starting at {0}. Please check again before you begin; forecasts can change.', [formatDayTime(step.time)]),
              style: AppText.body,
            ),
          ],
          for (final w in nearby) ...[
            const SizedBox(height: 6),
            Text(plainRegionWarning(w), style: AppText.body),
          ],
          if (afterWork case final text?) ...[
            const SizedBox(height: 6),
            Text(
              text,
              key: const ValueKey('after-work-warning'),
              style: AppText.body,
            ),
          ],
          if (next != null) ...[
            const SizedBox(height: 8),
            Text(next, style: AppText.subhead),
          ],
          if (slot != null && onUseSuggestion != null) ...[
            const SizedBox(height: 12),
            PillButton(
              tr('Use suggested time'),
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
                  ? trf('All {0} limits hold{1}', [all.length, slot == null ? '' : tr(' during the work')])
                  : trf('{0} of {1} limits break{2}', [broken, all.length, slot == null ? '' : tr(' during the work')]),
              style: AppText.title3,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(trf('Worst forecast value, {0}', [range]), style: AppText.subhead),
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
      detail = tr('No forecast value');
    } else if (s.breaks) {
      final from = formatClock(s.firstBreak!);
      final to = formatClock(s.lastBreak!.add(forecastStep));
      detail =
          '${s.breakWord[0].toUpperCase()}${s.breakWord.substring(1)} $from–$to'
          '${s.broken < s.lastBreak!.add(forecastStep).difference(s.firstBreak!) ? trf(' (on and off, {0})', [formatDuration(s.broken)]) : ''}';
    } else {
      final base = s.tight
          ? trf('Close to the limit at {0}', [formatClock(s.worstTime!)])
          : trf('Holds {0}', [range]);
      final l = later;
      final end = slotEnd;
      // Breaks after the work: say when, so "holds" is not read as all day.
      final first = l?.firstBreak;
      final after = end != null && first != null && !first.isBefore(end)
          ? first
          : null;
      detail = after == null
          ? base
          : trf('{0} · {1} from {2}', [base, s.breakWord, formatClock(after)]);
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
                trf('limit {0}', [r.limitShown]),
                style: AppText.subhead.copyWith(fontFeatures: tabularFigures),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
