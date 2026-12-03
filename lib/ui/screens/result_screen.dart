import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_tasks.dart';
import '../../ai/interfaces.dart';
import '../../ai/on_device_ai.dart';
import '../../ai/prompts.dart';
import '../../ai/voice.dart';
import '../../core/config.dart';
import '../../core/engine.dart';
import '../../core/explain.dart';
import '../../core/format.dart';
import '../../core/i18n.dart';
import '../../data/people.dart';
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

  /// Buttons in place of "Assign to a crew" (the week planner's job detail).
  final Widget? actions;

  const ResultScreen({super.key, required this.result, this.forManager = false, this.backLabel = 'Plan', this.actions});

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
  bool _hearing = false;

  /// Seconds left to undo after a start (0 = no undo shown).
  int _undoLeft = 0;
  Timer? _undoTimer;

  Assessment get a => widget.result.assessment;

  bool get _canStart => !widget.forManager && a.decision != Decision.noGo;

  @override
  void initState() {
    super.initState();
    _ai = context.read<AppState>().ai;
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

  /// No-Go: tell the site manager. Simulated: nothing is sent.
  void _tellManager(AppState app) {
    final manager = siteManagerOf(app.profile);
    showMessage(
      context,
      t('Message to {name}', {'name': manager.name}),
      t('No-Go for {task} at {site}, {when}. Please check the week.\n\n(Simulated: nothing is sent in this demo.)', {
        'task': a.task.label,
        'site': a.site.label,
        'when': formatDayTime(a.plannedStart),
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final color = verdictColor(a.decision);
    final slot = a.workSlot;
    // Amber note on a Go when a limit breaks near the work (never changes the decision).
    final drift = a.decision == Decision.go
        ? nearbyBreach(rows: widget.result.snapshot.rows, task: a.task, site: a.site, work: slot!, now: app.clock.now)
        : null;
    // What breaks at the planned start, one row per limit.
    final broken = a.decision == Decision.go ? const <LimitBreach>[] : (a.plannedBreach?.breaches ?? const <LimitBreach>[]);
    final day = siteDay(a.plannedStart);
    final dayLabel = widget.forManager ? formatDateLong(day) : formatRelativeDay(day, app.clock.today);

    final String big;
    final String small;
    switch (a.decision) {
      case Decision.go:
        big = formatSlot(slot!.start, slot.end);
        small = t('Be down by {time}', {'time': formatClock(slot.end)});
      case Decision.delay:
        big = formatSlot(slot!.start, slot.end);
        small = t('Not at {start} · down by {end}', {'start': formatClock(a.plannedStart), 'end': formatClock(slot.end)});
      case Decision.noGo:
        big = t('No safe window');
        small = t('In working hours, {hours}', {'hours': workingHoursText});
    }

    // The working hours of that day, 08:00–17:00 UTC.
    final timelineFrom = siteTimeToUtc(day, workStartMinutes);
    final timelineTo = siteTimeToUtc(day, workEndMinutes);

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
                  if (slot != null)
                    Text(
                      '${formatLocal(slot.start)} – ${formatLocal(slot.end)}',
                      style: AppText.caption.copyWith(color: Colors.white70),
                    ),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t('Why'), style: AppText.footnote),
                      const SizedBox(height: 6),
                      Text(explanations.explain(a), style: AppText.body),
                    ],
                  ),
                ),
                if (drift != null) ...[
                  const SizedBox(height: 12),
                  _Note(color: AppColors.delay, icon: Icons.warning_amber_rounded, text: driftText(drift, slot!)),
                ],
                if (broken.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  InsetCard(children: [
                    for (final b in broken) _LimitRow(breach: b, at: a.plannedBreach!.time),
                  ]),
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
                const SizedBox(height: 12),
                Text(
                  '${t('Green: all limits hold. Amber: close to a limit. Red: a limit breaks. Times are UTC.')} '
                  '${forecastLine(widget.result.snapshot)}',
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
                  if (widget.actions != null)
                    widget.actions!
                  else if (widget.forManager)
                    PillButton(
                      'Assign to a crew',
                      onPressed: slot == null ? null : () => showAssignCrewSheet(context, a),
                    )
                  else if (_undoLeft > 0) ...[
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
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(t('Ask your site manager to check the coming days.'), style: AppText.subhead),
                    ),
                    PillButton('Find the next safe day', busy: _searching, onPressed: _findNextSafeDay),
                    PillButton(
                      t('Tell {name}', {'name': siteManagerOf(app.profile).name}),
                      style: PillStyle.plain,
                      onPressed: () => _tellManager(app),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(t('WeDriGo checks the weather only.'), style: AppText.footnote),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One broken limit: "Wind gusts  16.3 m/s" over "Limit < 10 m/s · at 08:00".
class _LimitRow extends StatelessWidget {
  final LimitBreach breach;
  final DateTime at;

  const _LimitRow({required this.breach, required this.at});

  @override
  Widget build(BuildContext context) {
    final v = breach.value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(children: [
        const Icon(Icons.error_outline, color: AppColors.noGo, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(breach.rule.label, style: AppText.headline),
            Text(t('Limit {limit} · at {time}', {'limit': breach.rule.limitText, 'time': formatClock(at)}), style: AppText.subhead),
          ]),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: AppColors.noGo.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
          child: Text(
            v == null ? t('No data') : '${formatNumber(v)}${breach.rule.unitSuffix}',
            style: AppText.headline.copyWith(color: AppColors.noGo),
          ),
        ),
      ]),
    );
  }
}

/// A coloured note card with an icon.
class _Note extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String text;

  const _Note({required this.color, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: AppText.callout)),
        ]),
      );
}
