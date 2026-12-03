import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_tasks.dart';
import '../../ai/assistant.dart' show AiSource, AiText, explainAssessment;
import '../../ai/interfaces.dart';
import '../../ai/on_device_ai.dart';
import '../../ai/prompts.dart';
import '../../ai/voice.dart';
import '../../core/config.dart';
import '../../core/engine.dart';
import '../../core/explain.dart';
import '../../core/format.dart';
import '../../core/i18n.dart';
import '../../core/calendar_export.dart';
import '../../core/reason_rows.dart';
import '../../core/weather.dart' show WeatherRow;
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

/// Writes the "Why" text offline (rules). Online, the AI rewrites it in
/// plain words (see _ResultScreenState.initState).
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

  /// Buttons in place of "Assign to a technician" (the week planner's job detail).
  final Widget? actions;

  /// Manager's day: a limit that breaks within 4 h after the work slot.
  final StepCheck? turn;

  const ResultScreen({
    super.key,
    required this.result,
    this.forManager = false,
    this.backLabel = 'Plan',
    this.actions,
    this.turn,
  });

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  final _volume = VolumeUpPress();
  final _mic = VoiceInput();
  final _speaker = Speaker();
  late final OnDeviceAi _ai;
  bool _starting = false;
  bool _searching = false;

  /// Seconds left in the 2-minute listening window (0 = not listening).
  int _listenLeft = 0;
  Timer? _listenTimer;
  bool _voiceOff = false;

  /// The "Why" text in plain words from the AI, when online. Null until it
  /// arrives; the rule text is shown meanwhile and whenever the AI fails.
  AiText? _why;
  bool _hearing = false;

  /// Seconds left to undo after a start (0 = no undo shown).
  int _undoLeft = 0;
  Timer? _undoTimer;
  bool _rechecking = false;
  bool _savingLater = false;

  Assessment get a => widget.result.assessment;

  bool get _canStart => !widget.forManager && a.decision != Decision.noGo;

  @override
  void initState() {
    super.initState();
    _ai = context.read<AppState>().ai;
    // Online: ask the AI for the "Why" in plain words. Offline it fails
    // fast and the rule text stays.
    explainAssessment(a).then((why) {
      if (mounted && why.source == AiSource.groq) setState(() => _why = why);
    });
    if (_canStart) {
      // Hands busy: press volume up to start, or say "start task".
      _volume.start(_start);
      WidgetsBinding.instance.addPostFrameCallback((_) => _openVoiceWindow());
    }
  }

  @override
  void dispose() {
    _volume.stop();
    _listenTimer?.cancel();
    _undoTimer?.cancel();
    _mic.dispose();
    _speaker.stop();
    _ai.unload();
    super.dispose();
  }

  /// Loads the model and listens for "start task" for 2 minutes.
  Future<void> _openVoiceWindow() async {
    if (!_ai.available || !mounted) return;
    if (!await VoiceInput.askPermission(context)) return;
    if (!await _ai.ensureLoaded() || !mounted || _starting) return;
    if (!await _mic.listen(_heard) || !mounted) return;
    setState(() => _listenLeft = 120);
    _listenTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_listenLeft > 1) {
        setState(() => _listenLeft--);
      } else {
        _closeVoice();
      }
    });
  }

  /// Stops the microphone and frees the model's memory.
  Future<void> _closeVoice() async {
    _listenTimer?.cancel();
    if (mounted) {
      setState(() {
        _voiceOff = _listenLeft > 0 || _voiceOff;
        _listenLeft = 0;
      });
    }
    await _mic.stop();
    await _ai.unload();
  }

  /// One spoken phrase: keywords first, then the model. Unclear never starts.
  Future<void> _heard(Uint8List pcm) async {
    if (_hearing) return;
    _hearing = true;
    final text = await _ai.transcribe(pcm);
    final intent = text == null ? StartIntent.other : await classifyStart(text, _ai);
    _hearing = false;
    if (!mounted) return;
    if (_undoLeft > 0) {
      if (intent == StartIntent.cancel) _undo();
    } else if (intent == StartIntent.start) {
      _start();
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() => _starting = true);
    _volume.stop();
    _listenTimer?.cancel(); // the mic stays on 10 s more, for "cancel"
    final app = context.read<AppState>();
    await app.startTask(widget.result);
    if (!mounted) return;
    setState(() {
      _listenLeft = 0;
      _undoLeft = 10;
    });
    final downBy = formatClock(app.myActive?.phoneDownBy ?? a.workSlot!.end);
    unawaited(_speaker.say(sayTaskStarted(downBy), mic: _mic));
    _undoTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_undoLeft > 1) {
        setState(() => _undoLeft--);
      } else {
        _leave();
      }
    });
  }

  /// After the undo time: voice off, then the active task screen.
  Future<void> _leave() async {
    _undoTimer?.cancel();
    await _mic.stop();
    await _ai.unload();
    if (!mounted) return;
    // The root now shows the active task screen.
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  }

  Future<void> _undo() async {
    _undoTimer?.cancel();
    await context.read<AppState>().undoStart();
    await _closeVoice();
    if (!mounted) return;
    setState(() {
      _undoLeft = 0;
      _starting = false;
      _voiceOff = true;
    });
    _volume.start(_start);
    unawaited(_speaker.say(sayTaskCancelled));
  }

  /// No-Go: look at the next 5 days from the same start time.
  Future<void> _findNextSafeDay() async {
    setState(() => _searching = true);
    final next = await context.read<AppState>().findNextSafeDay(widget.result);
    if (!mounted) return;
    setState(() => _searching = false);
    if (next == null) {
      showMessage(context, 'No safe day found', 'None of the next 5 days has a long enough safe window from this start time.');
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultScreen(result: next, backLabel: 'No-Go')));
  }

  /// The work slot as a calendar file (.ics): Go the planned slot, Delay
  /// the later safe slot, with the verdict and reasons as at export time.
  Future<bool> _exportCalendar(AppState app) async {
    final slot = a.workSlot!;
    final task = a.task;
    final site = a.site;
    final details = <String>[
      'Work slot: ${formatDayTime(slot.start)}–${formatClock(slot.end)}',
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
        title: Text(t('Save to your calendar too?'), style: AppText.headline),
        content: Text(
          '${a.task.label}, ${formatDayTime(slot.start)}–${formatClock(slot.end)} '
          'goes to My jobs. You can also add it to your calendar.',
          style: AppText.body,
        ),
        actions: [
          TextButton(
            key: const ValueKey('jobs-only'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(t('Only My jobs'), style: AppText.headline.copyWith(color: AppColors.secondary)),
          ),
          TextButton(
            key: const ValueKey('add-to-calendar'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(t('Add to calendar'), style: AppText.headline.copyWith(color: AppColors.accent)),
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
          builder: (_) => ResultScreen(result: next, backLabel: widget.backLabel),
        ),
      );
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
    // Black on every banner fill: at least 8:1, readable in glare.
    const onBanner = AppColors.text;
    final slot = a.workSlot;
    final day = siteDay(a.plannedStart);
    final dayLabel = widget.forManager ? formatDateLong(day) : formatRelativeDay(day, app.clock.today);

    final String big;
    final String small;
    // The manager plans the day, so no "be down by" or "not at 09:00": the
    // planned time is just the start of working hours.
    final manager = widget.forManager;
    switch (a.decision) {
      case Decision.go:
        big = formatSlot(slot!.start, slot.end);
        small = manager
            ? t('Work must end by {time}', {'time': formatClock(slot.end)})
            : t('Be down by {time}', {'time': formatClock(slot.end)});
      case Decision.delay:
        big = formatSlot(slot!.start, slot.end);
        small = manager
            ? t('Weather allows a later start · work must end by {time}', {'time': formatClock(slot.end)})
            : t('Not at {start} · down by {end}', {'start': formatClock(a.plannedStart), 'end': formatClock(slot.end)});
      case Decision.noGo:
        big = t('No safe window');
        small = t('In working hours, {hours}', {'hours': workingHoursText});
    }

    // The working hours of that day, 08:00–17:00 UTC.
    final timelineFrom = siteTimeToUtc(day, workStartMinutes);
    final timelineTo = siteTimeToUtc(day, workEndMinutes);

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
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(AppSizes.cardRadius + 6)),
            ),
            padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 24),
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
                      a.decision.label.toUpperCase(),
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
                    child: Text(big, style: AppText.largeTitle.copyWith(color: onBanner, fontSize: 30)),
                  ),
                  const SizedBox(height: 2),
                  Text(small, style: AppText.body.copyWith(color: onBanner)),
                  if (slot != null)
                    Text(
                      '${formatLocal(slot.start)} – ${formatLocal(slot.end)}',
                      style: AppText.caption.copyWith(color: onBanner),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t('Why'), style: AppText.footnote),
                      const SizedBox(height: 6),
                      Text(_why?.text ?? explanations.explain(a), style: AppText.body),
                      const SizedBox(height: 6),
                      Text(t((_why?.source ?? AiSource.rules).label), style: AppText.caption),
                    ],
                  ),
                ),
                if (widget.turn case final turn? when slot != null) ...[
                  const SizedBox(height: 12),
                  _WeatherTurnCard(turn: turn, slotEnd: slot.end),
                ],
                if (widget.result.warning != null) ...[
                  const SizedBox(height: 12),
                  _YellowWarningCard(
                    result: widget.result,
                    busy: _rechecking,
                    // Only the technician's own plan can move; a manager's
                    // job keeps the time it was given.
                    onUseSuggestion: widget.forManager || widget.result.assignedJobId != null ? null : _useSuggestion,
                  ),
                ],
                const SizedBox(height: 16),
                TimelineBar(
                  rows: widget.result.snapshot.rows,
                  task: a.task,
                  from: timelineFrom,
                  to: timelineTo,
                  slot: slot,
                  startLabel: formatClockShort(timelineFrom),
                ),
                const SizedBox(height: 16),
                _LimitTable(a: a, rows: widget.result.snapshot.rows),
                if (sourceNote(widget.result.snapshot) case final note?) ...[
                  const SizedBox(height: 12),
                  Text(note, style: AppText.caption),
                ],
                const SizedBox(height: 12),
                Text(
                  t('Green: all limits hold. Amber: close to a limit. Red: a limit breaks. Times are UTC.'),
                  style: AppText.caption,
                ),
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
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.actions != null)
                    widget.actions!
                  else if (widget.forManager && slot == null) ...[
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
                  ] else if (widget.forManager) ...[
                    PillButton(
                      'Assign to a technician',
                      onPressed: () => showAssignSheet(context, a, turn: widget.turn),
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
                  ] else if (_undoLeft > 0) ...[
                    Text(t('Task started. Be down by {time}.', {'time': formatClock(slot!.end)}), style: AppText.headline),
                    const SizedBox(height: 8),
                    PillButton(t('Undo ({s} s)', {'s': '$_undoLeft'}), style: PillStyle.tinted, onPressed: _undo),
                  ] else if (_canStart) ...[
                    PillButton(t('Start task at {time}', {'time': formatClock(slot!.start)}), busy: _starting, onPressed: _start),
                    const SizedBox(height: 8),
                    if (_listenLeft > 0)
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        const Icon(Icons.mic, color: AppColors.noGo, size: 18),
                        const SizedBox(width: 6),
                        Text(t("Listening… say 'start task'"), style: AppText.footnote),
                        const SizedBox(width: 8),
                        Text('${_listenLeft ~/ 60}:${(_listenLeft % 60).toString().padLeft(2, '0')}',
                            style: AppText.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                      ])
                    else if (_voiceOff)
                      Text(t('Voice is off. Tap Start task or press volume up.'), style: AppText.footnote)
                    else
                      Text(t('Hands busy? Press volume up to start.'), style: AppText.footnote),
                    // Not for a job that is already in My jobs.
                    if (widget.result.assignedJobId == null)
                      TextButton.icon(
                        key: const ValueKey('start-later'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.text,
                          minimumSize: const Size.fromHeight(AppSizes.touch),
                          textStyle: AppText.headline,
                        ),
                        onPressed: _savingLater ? null : () => _startLater(app),
                        icon: const Icon(Icons.schedule_rounded),
                        label: Text(t('Start later')),
                      ),
                  ] else ...[
                    PillButton('Find the next safe day', busy: _searching, onPressed: _findNextSafeDay),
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
                  ],
                  const SizedBox(height: 6),
                  Text(t('WeDriGo checks the weather only.'), style: AppText.footnote),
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
    final after = gap <= Duration.zero ? 'right after the work ends' : '${formatDuration(gap)} after the work ends';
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
                  style: AppText.headline.copyWith(color: AppColors.warningText),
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
/// least 6 h after the check, plus the earliest safe slot in the next 7 days.
class _YellowWarningCard extends StatelessWidget {
  final CheckResult result;
  final bool busy;

  /// Null hides the button.
  final VoidCallback? onUseSuggestion;

  const _YellowWarningCard({required this.result, required this.busy, required this.onUseSuggestion});

  @override
  Widget build(BuildContext context) {
    final step = result.warning!;
    final slot = result.suggestedSlot;
    final String next;
    if (slot != null) {
      next = t('Earliest safe start in the next 7 days: {time}.', {'time': formatDayTime(slot.start)});
    } else if (result.suggestionError != null) {
      next = t('Could not check the next 7 days: no forecast for those days on this phone.');
    } else {
      next = t('No safe window in the next 7 days of available data.');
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
              Text(t('Yellow warning'), style: AppText.headline.copyWith(color: AppColors.warningText)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            t('At {time}, {what}. That is within {h} h of the planned work, and the forecast may still change.',
                {'time': formatDayTime(step.time), 'what': describeStep(step), 'h': '${yellowWarningMargin.inHours}'}),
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
    final whole = slot == null ? null : {for (final s in limitSummaries(a, rows)) s.rule: s};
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
            if (i > 0) const Divider(height: 0.5, thickness: 0.5, indent: 16, color: AppColors.separator),
            _LimitRow(all[i], range: range, later: whole?[all[i].rule], slotEnd: slot?.end),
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
    final value = s.worst == null ? '–' : '${formatNumber(s.worst!)}${r.unitShown}';
    final String detail;
    if (s.worst == null) {
      detail = t('No forecast value');
    } else if (s.breaks) {
      final from = formatClock(s.firstBreak!);
      final to = formatClock(s.lastBreak!.add(forecastStep));
      detail =
          '${s.breakWord[0].toUpperCase()}${s.breakWord.substring(1)} $from–$to'
          '${s.broken < s.lastBreak!.add(forecastStep).difference(s.firstBreak!) ? ' (${t('on and off, {time}', {'time': formatDuration(s.broken)})})' : ''}';
    } else {
      final base = s.tight ? t('Close to the limit at {time}', {'time': formatClock(s.worstTime!)}) : t('Holds {range}', {'range': range});
      final l = later;
      final end = slotEnd;
      // Breaks after the work: say when, so "holds" is not read as all day.
      final first = l?.firstBreak;
      final after = end != null && first != null && !first.isBefore(end) ? first : null;
      detail = after == null ? base : '$base · ${t('{what} from {time}', {'what': s.breakWord, 'time': formatClock(after)})}';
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
              Text(
                t('limit {limit}', {'limit': r.limitShown}),
                style: AppText.subhead.copyWith(fontFeatures: tabularFigures),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


